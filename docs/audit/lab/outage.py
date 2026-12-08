"""Persistência e replay de segmentos sintéticos de 5 min em SQLite e PG, apenas locais."""
import hashlib
import json
import sqlite3
import sys
import time
from pathlib import Path

import psycopg

socket = Path(sys.argv[1]).resolve()
if socket.parent.parent != Path("/tmp") or not socket.parent.name.startswith("truckbox-load.") or socket.name != "socket":
    raise SystemExit("Use run.sh outage em um cluster novo.")

WINDOWS_PER_CHUNK = 30
BYTES_PER_WINDOW = 3200
CHUNK_BYTES = WINDOWS_PER_CHUNK * BYTES_PER_WINDOW


def make_chunk(test, device, chunk):
    identity = f"{test}/{device}/{chunk}".encode("ascii")
    return hashlib.shake_256(identity).digest(CHUNK_BYTES)


def open_local(path):
    db = sqlite3.connect(path)
    db.execute("pragma journal_mode=WAL")
    db.execute("pragma synchronous=FULL")
    return db


def deliver(cloud, test, device, chunk, digest, payload):
    with cloud.transaction():
        row = cloud.execute("""insert into archive values (%s,%s,%s,%s,%s)
            on conflict do nothing returning digest""", (test, device, chunk, digest, payload)).fetchone()
        if row is None:
            row = cloud.execute("""select digest from archive where test=%s and device=%s and chunk=%s""",
                                (test, device, chunk)).fetchone()
        if row[0] != digest:
            raise AssertionError("conflito de conteúdo")
    return row[0]


def simulate(cloud, devices, days):
    test = f"{devices}x{days}"
    path = socket.parent / (test + ".sqlite3")
    per_device = days * 24 * 12
    spool = open_local(path)
    spool.execute("""create table spool(device int,chunk int,digest blob,data blob,acked int default 0,
                      primary key(device,chunk))""")
    start = time.monotonic()
    for chunk in range(per_device):
        for device in range(devices):
            data = make_chunk(test, device, chunk)
            with spool:
                spool.execute("insert into spool(device,chunk,digest,data) values(?,?,?,?)",
                              (device, chunk, hashlib.sha256(data).digest(), data))
        if chunk == per_device // 2:
            spool.close()
            spool = open_local(path)
    spool.close()
    spool_bytes = path.stat().st_size
    spool = open_local(path)
    failed_acks = 0
    # Rodízio entre todos os produtores. A primeira reentrega ocorre após fechar/reabrir o leitor.
    for chunk in range(per_device):
        for device in range(devices):
            digest, payload = spool.execute("select digest,data from spool where device=? and chunk=? and acked=0",
                                            (device, chunk)).fetchone()
            assert hashlib.sha256(payload).digest() == digest
            ack = deliver(cloud, test, device, chunk, digest, payload)
            if chunk % 97 == 0:
                failed_acks += 1
                if chunk == 0 and device == 0:
                    spool.close()
                    spool = open_local(path)
                pending = spool.execute("select acked from spool where device=? and chunk=?", (device, chunk)).fetchone()
                assert pending == (0,)
                ack = deliver(cloud, test, device, chunk, digest, payload)
            if ack != digest:
                raise AssertionError("ACK divergente")
            with spool:
                spool.execute("update spool set acked=1 where device=? and chunk=?", (device, chunk))
    assert spool.execute("select count(*) from spool where acked=0").fetchone()[0] == 0
    spool.close()
    groups = cloud.execute("""select device,count(*),min(chunk),max(chunk) from archive
                           where test=%s group by device order by device""", (test,)).fetchall()
    assert groups == [(d, per_device, 0, per_device-1) for d in range(devices)]
    with cloud.transaction(), cloud.cursor(name="audit_restore") as archive:
        archive.itersize = 32
        archive.execute("select device,chunk,digest,payload from archive where test=%s", (test,))
        for device, chunk, digest, payload in archive:
            assert hashlib.sha256(payload).digest() == digest
            assert payload == make_chunk(test, device, chunk)
    print(json.dumps(dict(trucks=devices, days=days, chunk_windows=WINDOWS_PER_CHUNK,
                          chunks=devices*per_device, windows=devices*per_device*WINDOWS_PER_CHUNK,
                          payload_bytes=devices*per_device*CHUNK_BYTES, sqlite_bytes_at_reopen=spool_bytes,
                          lost_ack_reoffers=failed_acks, duration_s=round(time.monotonic()-start, 2),
                          restored_byte_for_byte=True)), flush=True)


with psycopg.connect(host=str(socket), port=55439, dbname="postgres", autocommit=True) as conn:
    conn.execute("""create table archive(test text,device int,chunk int,digest bytea,payload bytea,
                 primary key(test,device,chunk))""")
    scenarios = [(3, 1), (3, 3)] if sys.argv[2:] == ["three"] else [(5, 1), (1, 30)]
    for trucks, days in scenarios:
        simulate(conn, trucks, days)
