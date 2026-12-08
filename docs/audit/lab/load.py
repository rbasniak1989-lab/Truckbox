"""Ensaio sintético do contrato de ingestão proposto. Requer o socket criado por run.sh."""
import json
import math
import os
import statistics
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import psycopg

socket = Path(sys.argv[1]).resolve()
if socket.parent.parent != Path("/tmp") or not socket.parent.name.startswith("truckbox-load.") or socket.name != "socket":
    raise SystemExit("Use run.sh para criar um cluster isolado.")
local = threading.local()


def connect():
    return psycopg.connect(host=str(socket), port=55439, dbname="postgres", autocommit=True)


def worker_connection():
    if not hasattr(local, "conn"):
        local.conn = connect()
    return local.conn


def output(**fields):
    print(json.dumps(fields, sort_keys=True), flush=True)


def p95(values):
    return round(sorted(values)[math.ceil(0.95 * len(values)) - 1], 3)


def ingest(job):
    truck, first, size = job
    conn = worker_connection()
    start = time.perf_counter()
    # Cada janela representa dez segundos. Financeiro e objetos brutos ficam fora deste ensaio.
    with conn.transaction():
        conn.execute("""
            WITH fresh AS (
                INSERT INTO sample
                SELECT %s::int, g, md5(g::text), g %% 1000 FROM generate_series(%s::int,%s::int) g
                ON CONFLICT DO NOTHING RETURNING truck,seq,value
            ), gps AS (
                INSERT INTO gps SELECT truck,seq*2+p,value FROM fresh CROSS JOIN generate_series(0,1) p
            ), health AS (
                INSERT INTO health SELECT truck,seq,value FROM fresh WHERE seq %% 6=0
            )
            INSERT INTO latest SELECT truck,max(seq) FROM fresh GROUP BY truck
            ON CONFLICT(truck) DO UPDATE SET seq=excluded.seq WHERE excluded.seq>latest.seq
            """, (truck, first, first + size - 1))
        conn.execute("INSERT INTO receipt VALUES (%s,%s,%s) ON CONFLICT DO NOTHING", (truck, first, size))
    return (time.perf_counter() - start) * 1000


def submit_all(pool, jobs):
    before = time.perf_counter()
    pending = [pool.submit(ingest, job) for job in jobs]
    latencies = [f.result() for f in pending]
    elapsed = time.perf_counter() - before
    return elapsed, latencies


def run_scenario(conn, live_pool, replay_pool, n):
    ids = [n * 1000 + t for t in range(n)]
    live_jobs = [(t, seq, 1) for seq in range(361, 397) for t in ids]
    old_jobs = [(t, seq, 30) for seq in range(1, 361, 30) for t in ids]
    lsn = conn.execute("select pg_current_wal_insert_lsn()").fetchone()[0]
    before = time.perf_counter()
    # Ambas as filas têm trabalho disponível desde o início. Slots independentes.
    live = [live_pool.submit(ingest, job) for job in live_jobs]
    old = [replay_pool.submit(ingest, job) for job in old_jobs]
    hot_lat = [f.result() for f in live]
    replay_lat = [f.result() for f in old]
    elapsed = time.perf_counter() - before
    wal = int(conn.execute("select pg_wal_lsn_diff(pg_current_wal_insert_lsn(),%s)", (lsn,)).fetchone()[0])
    # Perda simulada de ACK após COMMIT. Reentrega com agrupamento original e alternativo.
    retry = [(t, 1, 30) for t in ids] + [(t, 1, 15) for t in ids]
    submit_all(replay_pool, retry)
    expected = {"sample": 396*n, "gps": 792*n, "health": 66*n, "receipt": 49*n}
    for table, count in expected.items():
        actual = conn.execute(f"select count(*) from {table} where truck=any(%s)", (ids,)).fetchone()[0]
        assert actual == count, (table, actual, count)
    # Unicidade + limites + contagem por veículo provam a cobertura da sequência 1..396.
    audit = conn.execute("""
        select count(*) from (select truck from sample where truck=any(%s) group by truck
        having count(*)=396 and min(seq)=1 and max(seq)=396) covered
        """, (ids,)).fetchone()[0]
    assert audit == n
    assert conn.execute("select count(*) from latest where truck=any(%s) and seq=396", (ids,)).fetchone()[0] == n
    output(phase="burst", trucks=n, seconds=round(elapsed, 4), windows=n*396, transactions=n*48,
           windows_per_s=round(n*396/elapsed, 1), wal_bytes=wal, live_commit_p95_ms=p95(hot_lat),
           replay_commit_p95_ms=p95(replay_lat), retry_requests=len(retry), integrity="pass")


def run_paced(conn, pool):
    count = 240
    read_latency, futures, submitted = [], [], []
    start = time.perf_counter()
    for i in range(count):
        target = start + i / 4
        time.sleep(max(0, target - time.perf_counter()))
        truck = 800000 + i % 5
        futures.append(pool.submit(ingest, (truck, i // 5 + 1, 1)))
        submitted.append(time.perf_counter())
        before = time.perf_counter()
        conn.execute("select seq from latest where truck=%s", (truck,)).fetchone()
        read_latency.append((time.perf_counter() - before) * 1000)
    commits = [f.result() for f in futures]
    assert conn.execute("select count(*) from sample where truck>=800000").fetchone()[0] == count
    assert conn.execute("select count(*) from latest where truck>=800000 and seq=48").fetchone()[0] == 5
    output(phase="paced", trucks=5, windows=count, seconds=round(time.perf_counter()-start, 3),
           submitted_per_s=round((count-1)/(submitted[-1]-submitted[0]), 3), commit_p95_ms=p95(commits),
           read_p95_ms=p95(read_latency), mean_commit_ms=round(statistics.mean(commits), 3), integrity="pass")


def main():
    with connect() as conn:
        settings = conn.execute("""select version(), current_setting('fsync'),current_setting('synchronous_commit'),
                                current_setting('shared_buffers'),current_setting('listen_addresses')""").fetchone()
        assert settings[1:3] == ("on", "on") and settings[4] == ""
        output(phase="environment", postgres=settings[0], fsync=settings[1], synchronous_commit=settings[2],
               shared_buffers=settings[3], cpu_quota=Path("/sys/fs/cgroup/cpu.max").read_text().strip()
               if os.path.exists("/sys/fs/cgroup/cpu.max") else None)
        conn.execute("create table sample(truck int,seq int,payload text,value int,primary key(truck,seq))")
        conn.execute("create table gps(truck int,seq int,value int,primary key(truck,seq))")
        conn.execute("create table health(truck int,seq int,value int,primary key(truck,seq))")
        conn.execute("create table latest(truck int primary key,seq int)")
        conn.execute("create table receipt(truck int,first_seq int,size int,primary key(truck,first_seq,size))")
        with ThreadPoolExecutor(4) as live, ThreadPoolExecutor(2) as replay:
            for n in (1, 5, 10, 25, 50, 100):
                run_scenario(conn, live, replay, n)
            run_paced(conn, live)


if __name__ == "__main__":
    main()
