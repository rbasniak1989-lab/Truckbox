"""Compara páginas idênticas e efeitos concorrentes de uma ordenação sintética em banco local."""
import json
import statistics
import sys
import threading
import time
from pathlib import Path

import psycopg

socket = Path(sys.argv[1]).resolve()
if socket.parent.parent != Path("/tmp") or not socket.parent.name.startswith("truckbox-load.") or socket.name != "socket":
    raise SystemExit("Use run.sh queries em um cluster novo.")


def connect():
    return psycopg.connect(host=str(socket), port=55439, dbname="postgres", autocommit=True)


def print_row(**row):
    print(json.dumps(row, sort_keys=True), flush=True)


def run_reads(conn, label, query):
    timings = []
    blocks = []
    for _ in range(15):
        doc = conn.execute("explain (analyze,buffers,format json) " + query).fetchone()[0][0]
        plan = doc["Plan"]
        timings.append(doc["Execution Time"])
        blocks.append(plan["Shared Hit Blocks"] + plan["Shared Read Blocks"])
    print_row(test=label, median_ms=round(statistics.median(timings), 3),
              median_buffer_accesses=statistics.median(blocks), repetitions=len(timings))


def competing_sort(ready, end, counters, errors):
    try:
        with connect() as conn:
            conn.execute("set work_mem='1MB'")
            while not end.is_set():
                ready.set()
                plan = conn.execute("""explain (analyze,buffers,format json)
                    select seq from history order by hash""").fetchone()[0][0]["Plan"]
                counters.append(plan["Temp Written Blocks"])
    except Exception as error:
        errors.append(error)
        ready.set()


with connect() as conn:
    conn.execute("create table history(truck int,seq int,hash text,payload text,primary key(truck,seq))")
    conn.execute("""insert into history select 1,seq,md5(seq::text),repeat(md5(seq::text),16)
                    from generate_series(1,120000) seq""")
    conn.execute("analyze history")
    select = "select seq,payload from history where truck=1"
    offset = select + " order by seq desc limit 50 offset 60000"
    cursor = select + " and seq<60001 order by seq desc limit 50"
    assert conn.execute(offset).fetchall() == conn.execute(cursor).fetchall()
    run_reads(conn, "offset_60000", offset)
    run_reads(conn, "cursor_same_rows", cursor)
    ready, end = threading.Event(), threading.Event()
    counters, errors = [], []
    thread = threading.Thread(target=competing_sort, args=(ready, end, counters, errors))
    thread.start()
    try:
        if not ready.wait(10):
            raise RuntimeError("a carga concorrente não iniciou")
        deadline = time.monotonic() + 10
        while not counters and not errors and time.monotonic() < deadline:
            time.sleep(0.01)
        if errors or not counters:
            raise RuntimeError("ordenação concorrente sem primeira medição")
        run_reads(conn, "offset_with_sort", offset)
        run_reads(conn, "cursor_with_sort", cursor)
    finally:
        end.set()
        thread.join()
    if errors:
        raise errors[0]
    print_row(test="synthetic_sort", executions=len(counters), temp_blocks_written=sum(counters),
              block_bytes=int(conn.execute("show block_size").fetchone()[0]), rows=120000)
