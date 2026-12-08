"""Ensaio local de cópia incremental, recuperação e recibos. Usa somente diretórios temporários."""
import hashlib
import json
import sqlite3
import tempfile
import time
from contextlib import closing
from pathlib import Path


DAY=86_400
SCHEMA="""
create table fact(vehicle integer,seq integer,value text not null,primary key(vehicle,seq));
create table expense(business_id text primary key,cents integer not null);
"""


def digest(data):
    return hashlib.sha256(data).hexdigest()


def records(segment):
    return [(v,seq,f"frame-{v}-{seq}") for seq in range(segment*30+1,(segment+1)*30+1)
            for v in range(1,6)]


def admit(db,rows):
    """A reaplicação confirma o conteúdo e usa a identidade permanente da operação."""
    db.executemany("insert into fact values (?,?,?) on conflict do nothing",rows)
    for v,seq,value in rows:
        if db.execute("select value from fact where vehicle=? and seq=?",(v,seq)).fetchone()!=(value,):
            raise ValueError("Conflito de conteúdo")
        if seq%360==0:
            db.execute("insert into expense values (?,?) on conflict do nothing",(f"expense-{v}-{seq}",v*100))


def checksum_db(db):
    h=hashlib.sha256()
    for query in ("select * from fact order by vehicle,seq","select * from expense order by business_id"):
        for row in db.execute(query):
            h.update((json.dumps(row)+"\n").encode())
    return h.hexdigest()


def restore(db,archive,manifest):
    for slot,expected in manifest:
        body=(archive/f"{slot}.json").read_bytes()
        if digest(body)!=expected:
            raise ValueError("Cópia inconsistente")
        with db:
            admit(db,json.loads(body))


def lookup(proof,tenant,k,server_time,_device_time):
    """O relógio local do cliente não é autoridade do prazo."""
    item=proof.get((tenant,k))
    if item is None or server_time-item[0]>90*DAY:
        return "reconciliation"
    return item[1]


def main():
    with tempfile.TemporaryDirectory(prefix="truckbox-restore-") as tmp:
        root=Path(tmp)
        archive=root/"offsite-simulado"
        archive.mkdir()
        with closing(sqlite3.connect(root/"origin.db")) as src, closing(sqlite3.connect(root/"base.db")) as base:
            src.executescript(SCHEMA)
            manifest=[]
            for slot in range(288):
                with src:
                    admit(src,records(slot))
                if slot==143:
                    src.backup(base)
                if 144<=slot<287:
                    data=src.execute("select * from fact where seq between ? and ? order by seq,vehicle",
                                     (slot*30+1,(slot+1)*30)).fetchall()
                    body=json.dumps(data,separators=(",",":")).encode()
                    (archive/f"{slot}.json").write_bytes(body)
                    manifest.append((slot,digest(body)))
            expected=checksum_db(src)
            expected_money=src.execute("select count(*),sum(cents) from expense").fetchone()
            (archive/"manifest.json").write_text(json.dumps(manifest))
            with closing(sqlite3.connect(root/"recovered.db")) as target:
                start=time.monotonic()
                base.backup(target)
                restored_manifest=json.loads((archive/"manifest.json").read_text())
                assert [slot for slot,_ in restored_manifest]==list(range(144,287))
                restore(target,archive,restored_manifest)
                before=target.execute("select count(*) from fact").fetchone()[0]
                assert before==43050
                with target:
                    admit(target,records(287))
                    admit(target,records(287))  # ACK perdido na reentrega.
                assert checksum_db(target)==expected
                assert target.execute("select count(*),sum(cents) from expense").fetchone()==expected_money
                elapsed=time.monotonic()-start
                first_slot,expected_hash=manifest[0]
                (archive/f"{first_slot}.json").write_bytes(b"corrupt-test-fixture")
                try:
                    restore(target,archive,[(first_slot,expected_hash)])
                except ValueError as exc:
                    assert str(exc)=="Cópia inconsistente"
                else:
                    raise AssertionError("Objeto corrompido aceito")
        proof={("fleet-A","seq-1"):(0,"receipt-1")}
        assert lookup(proof,"fleet-A","seq-1",89*DAY,300*DAY)=="receipt-1"
        assert lookup(proof,"fleet-A","seq-1",91*DAY,-DAY)=="reconciliation"
        assert lookup(proof,"fleet-B","seq-1",89*DAY,0)=="reconciliation"
        print(json.dumps(dict(trucks=5,windows=43200,restored_from_base_and_archive=before,
                              local_replay_windows=150,archive_interval_seconds=300,
                              duplicate_reoffer_windows=150,expense_count=expected_money[0],
                              sum_cents=expected_money[1],data_and_business_hash_match=True,
                              restore_and_verify_host_seconds=round(elapsed,3),corruption_rejected=True,
                              old_unknown_offer_held=True,cross_tenant_receipt_unavailable=True)))


if __name__=="__main__":
    main()
