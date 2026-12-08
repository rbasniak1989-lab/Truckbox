"""Contratos propostos na revisão 005, em um PostgreSQL descartável por execução."""
import csv
import hashlib
import json
import math
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from pathlib import Path

import psycopg


def result(test, **values):
    print(json.dumps({"test": test, **values}, sort_keys=True))


def history(conn):
    conn.execute("""create table sample(
        id int primary key, truck int, epoch int, seq int, published int, value int)""")
    conn.execute("""insert into sample select i, 1, 1+(i-1)/8, 1+(i-1)%8, 1, i*11
        from generate_series(1,24) i""")
    conn.execute("insert into sample values (25,2,1,8,1,999)")
    fields = "select seq,id,epoch,value from sample where truck=1 and published<=1"
    order = " order by seq desc,id desc"
    baseline = conn.execute(fields + order).fetchall()
    rows, cursor, pages = [], None, 0
    while True:
        if cursor is None:
            page = conn.execute(fields + order + " limit 5").fetchall()
        else:
            page = conn.execute(fields + " and (seq,id)<(%s,%s)" + order + " limit 5", cursor).fetchall()
        if not page:
            break
        rows.extend(page)
        cursor = page[-1][:2]
        pages += 1
        if pages == 1:
            conn.execute("insert into sample values (26,1,4,2,2,286)")
    assert rows == baseline and len({row[1] for row in rows}) == 24
    assert conn.execute("select count(*) from sample where truck=1 and published<=2").fetchone()[0] == 25
    result("legacy_cursor_sealed_revision", pages=pages, rows=len(rows), epochs=3,
           next_revision_rows=25, late_insert_excluded=True)


def projection(conn):
    conn.execute("""create table frames(id int primary key, sig text, captured int, value int, valid boolean);
        create table state(sig text primary key, captured int, id int, value int)""")
    frames = [(1,"rpm",10,400,True),(2,"fuel",4,50,True),(3,"rpm",20,600,True),
              (4,"rpm",12,420,True),(5,"fuel",25,0,False),(6,"rpm",20,620,True)]
    reference = """select distinct on(sig) sig,captured,id,value from frames
        where valid order by sig,captured desc,id desc"""
    for frame in frames:
        conn.execute("insert into frames values (%s,%s,%s,%s,%s)", frame)
        conn.execute("""insert into state select sig,captured,id,value from frames where id=%s and valid
            on conflict(sig) do update set (captured,id,value)=(excluded.captured,excluded.id,excluded.value)
            where (state.captured,state.id)<(excluded.captured,excluded.id)""", (frame[0],))
        assert conn.execute(reference).fetchall() == conn.execute("select * from state order by sig").fetchall()
    age = conn.execute("select 30-captured from state where sig='fuel'").fetchone()[0]
    assert age == 26
    result("incremental_vs_history", revisions_compared=len(frames), signals=2, fuel_age_seconds=age)


def offer(conn, key, business_id, payload):
    digest = hashlib.sha256(payload.encode()).hexdigest()
    conn.execute("""insert into inbox values (%s,%s,%s) on conflict(k) do nothing""",
                 (key, business_id, digest))
    saved_id, saved_hash = conn.execute("select biz,sha from inbox where k=%s", (key,)).fetchone()
    if (saved_id, saved_hash) != (business_id, digest):
        conn.execute("insert into conflicts values (%s,%s) on conflict do nothing", (key, digest))
        return None
    conn.execute("insert into receipt values (%s,%s) on conflict(k) do nothing", (key, digest))
    return conn.execute("select sha from receipt where k=%s", (key,)).fetchone()[0]


def project_receipts(conn):
    for key, business_id, digest in conn.execute("""select k,biz,sha from inbox
            where k not in (select k from processed) order by k""").fetchall():
        conn.execute("insert into ledger values (%s,%s) on conflict(biz) do nothing", (business_id, digest))
        assert conn.execute("select sha from ledger where biz=%s", (business_id,)).fetchone()[0] == digest
        conn.execute("insert into processed values (%s)", (key,))


def receipts(connect):
    with connect() as conn:
        conn.execute("""create table inbox(k text primary key, biz text not null, sha text not null);
            create table receipt(k text primary key references inbox(k), sha text not null);
            create table conflicts(k text,sha text,primary key(k,sha));
            create table ledger(biz text primary key,sha text not null);
            create table processed(k text primary key references receipt(k))""")
        conn.commit()
        offer(conn, "boot1/1", "trip-open", "open")
        conn.rollback()
        assert conn.execute("select count(*) from inbox").fetchone()[0] == 0
        assert conn.execute("select count(*) from receipt").fetchone()[0] == 0
        original = offer(conn, "boot1/1", "trip-open", "open")
        conn.commit()  # A conexão termina sem entregar o ACK ao produtor.
    with connect() as conn:
        assert original == offer(conn, "boot1/1", "trip-open", "open")
        assert offer(conn, "boot1/1", "trip-open", "changed") is None
        assert offer(conn, "boot2/1", "trip-open", "open") == original
        assert offer(conn, "boot2/2", "expense", "100 cents")
        conn.commit()
        project_receipts(conn)
        conn.rollback()
        assert conn.execute("select count(*) from ledger").fetchone()[0] == 0
        assert conn.execute("select count(*) from processed").fetchone()[0] == 0
        project_receipts(conn)
        conn.commit()
        project_receipts(conn)
        counts = conn.execute("""select (select count(*) from receipt),(select count(*) from conflicts),
            (select count(*) from processed),(select count(*) from ledger)""").fetchone()
        assert counts == (3,1,3,2)
        result("commit_lost_ack_and_worker_rollback", receipts=counts[0], conflicts=counts[1],
               processed=counts[2], business_effects=counts[3], same_receipt_after_reconnect=True)


def screens(connect):
    with connect() as db:
        db.execute("""create table history_ui(rev int primary key, payload text not null);
            insert into history_ui select i,repeat(md5(i::text),8) from generate_series(1,2500) i;
            create table ui_state as select * from history_ui where rev>=2000;
            alter table ui_state add primary key(rev);
            create table ca_run_mock(id bigint generated always as identity primary key);
            create table push_mock(id bigint primary key references ca_run_mock(id))""")

    def competitor(sync):
        with connect() as worker:
            for _ in range(4):
                sync.wait()
                with worker.transaction():
                    job = worker.execute("insert into ca_run_mock default values returning id").fetchone()[0]
                    worker.execute("insert into push_mock values (%s)", (job,))
                sync.wait()
        return 4

    for competing in (False, True):
        for mode in ("history", "state"):
            sync = threading.Barrier(2, timeout=5)
            with ThreadPoolExecutor(max_workers=1) as pool, connect() as db:
                work = pool.submit(competitor, sync) if competing else None
                calls = {"open": 0, "hidden": 0, "closed": 0}
                times, rows = [], 0
                try:
                    # Quatro ciclos de 3 min simulados. A tela fecha de fato no último minuto.
                    for tick in range(144):
                        phase = tick % 36
                        visible = "open" if phase < 12 or 22 <= phase < 24 else "hidden" if phase < 24 else "closed"
                        if visible == "closed" or (mode == "state" and visible == "hidden"):
                            continue
                        rev = 2000 + tick // 2
                        if competing and phase == 0:
                            sync.wait()
                        started = time.perf_counter()
                        if mode == "history":
                            records = db.execute("""select * from history_ui where rev<=%s
                                order by rev desc limit 180""", (rev,)).fetchall()
                        else:
                            records = db.execute("select * from ui_state where rev=%s", (rev,)).fetchall()
                        times.append(1000 * (time.perf_counter()-started))
                        if competing and phase == 0:
                            sync.wait()
                        calls[visible] += 1
                        rows += len(records)
                        assert records[0] == (rev, hashlib.md5(str(rev).encode()).hexdigest()*8)
                except BaseException:
                    sync.abort()
                    raise
                jobs = work.result() if work else 0
                assert calls["open"] == 56 and calls["closed"] == 0
                assert calls["hidden"] == (40 if mode == "history" else 0)
                ordered = sorted(times)
                result("screen_schedule", mode=mode, competing=competing, requests=calls,
                       sql_rows_returned=rows, mock_notification_commits=jobs,
                       p95_ms=round(ordered[math.ceil(len(ordered)*0.95)-1],3),
                       p99_ms=round(ordered[math.ceil(len(ordered)*0.99)-1],3))


def fuel():
    path = Path(__file__).resolve().parents[1] / "evidence" / "review-005-fuel.csv"
    with path.open() as source:
        points = {(r["trip"], r["point"]): r for r in csv.DictReader(source)}
    a, b, c = [points["T07", point] for point in ("A", "B", "C")]
    first, second, last = [Decimal(p["counter_minus_unverified_trip_anchor_l"]) for p in (a, b, c)]
    projected = Decimal(c["cloud_rate_trip_l"])
    interval_km = Decimal(b["distance_km"]) - Decimal(a["distance_km"])
    assert second-first == Decimal("19.873412") and interval_km == Decimal("31.5432")
    assert last-projected == Decimal("19.2097013811445")
    for trip in ("T04", "T05"):
        ref = points[trip, "reference"]
        assert abs(Decimal(ref["distance_km"]) - Decimal(c["distance_km"])) <= Decimal("0.0001")
        assert Decimal(points[trip, "below"]["distance_km"]) < Decimal(c["distance_km"])
    assert not points["T04", "reference"]["counter_minus_unverified_trip_anchor_l"]
    result("T07_conditional_arithmetic", observed_interval_L=str(second-first),
           interval_km=str(interval_km), conditional_trip_delta_L=str(last), comparison_trips=2,
           difference_to_projection_L=str(last-projected), initial_anchor_validated=False)


def main():
    socket = Path(sys.argv[1]).resolve()
    if socket.parent.parent != Path("/tmp") or not socket.parent.name.startswith("truckbox-load.") or socket.name != "socket":
        raise SystemExit("Use sh lab/run.sh review_005 em um cluster local novo.")

    def connect():
        return psycopg.connect(host=str(socket), port=55439, dbname="postgres")

    with connect() as conn:
        result("engine", version=conn.info.server_version)
        history(conn)
        projection(conn)
    receipts(connect)
    screens(connect)
    fuel()


if __name__ == "__main__":
    main()
