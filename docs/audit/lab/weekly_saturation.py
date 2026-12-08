"""Rajada limitada de 9.072 corpos de 3.200 B por degrau, em cluster local recém-criado."""
import hashlib
import json
import math
import re
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import psycopg

socket=sys.argv[1]
if not re.fullmatch(r"/tmp/truckbox-load\.[\w-]+/socket",socket):
    raise SystemExit("Use lab/run.sh weekly_saturation no socket do laboratório.")
ROWS=9072
BATCH=24


def conn():
    return psycopg.connect(host=socket,port=55439,dbname="postgres",autocommit=True)


def perc(values,n):
    return round(sorted(values)[math.ceil(len(values)*n)-1],3)


def io():
    devices={}
    for line in Path("/sys/fs/cgroup/io.stat").read_text().splitlines():
        device,*items=line.split()
        devices[device]={k:int(v) for k,v in (x.split("=") for x in items)}
    return devices


def usage():
    data=dict(x.split() for x in Path("/sys/fs/cgroup/cpu.stat").read_text().splitlines())
    return int(data["usage_usec"])


def run(db,clients):
    name=f"mixed_{clients}"
    db.execute(f"create table {name}(fleet int,t int,s int,h bytea,body bytea,primary key(fleet,t,s))")
    db.execute(f"create index on {name}(t,s desc)")
    before=db.execute("select pg_current_wal_insert_lsn()::text").fetchone()[0]
    stop=threading.Event()
    barrier=threading.Barrier(clients+2)
    def writer(k):
        times=[];retries=0
        with conn() as cx:
            barrier.wait()
            for blk in range(k,ROWS//BATCH,clients):
                ids=list(range(blk*BATCH+1,(blk+1)*BATCH+1))
                bodies=[hashlib.shake_256(f"truck/{i%3}/seq/{i}".encode()).digest(3200) for i in ids]
                hashes=[hashlib.sha256(b).digest() for b in bodies]
                q=f"""insert into {name} select mod(t,2),t,s,h,body from
                      unnest(%s::int[],%s::int[],%s::bytea[],%s::bytea[]) a(t,s,h,body)
                      on conflict do nothing"""
                args=([x%3 for x in ids],ids,hashes,bodies)
                t=time.monotonic()
                with cx.transaction():
                    assert cx.execute(q,args).rowcount==BATCH
                    if blk%10==0:
                        assert cx.execute(q,args).rowcount==0
                        stored=cx.execute(f"select h from {name} where s=any(%s::int[]) order by s",(ids,)).fetchall()
                        assert [r[0] for r in stored]==hashes
                        retries+=BATCH
                times.append((time.monotonic()-t)*1000)
        return times,retries
    def reader():
        samples=[];ram_peak=0
        with conn() as cx:
            barrier.wait()
            while not stop.is_set():
                t=time.monotonic()
                cx.execute(f"select s,h from {name} where t=1 and fleet=1 order by s desc limit 1").fetchone()
                samples.append((time.monotonic()-t)*1000)
                ram_peak=max(ram_peak,int(Path("/sys/fs/cgroup/memory.current").read_text()))
                time.sleep(.005)
        return samples,ram_peak
    with ThreadPoolExecutor(max_workers=clients+1) as pool:
        read=pool.submit(reader);jobs=[pool.submit(writer,k) for k in range(clients)]
        i0=io();c0=usage();start=time.monotonic();barrier.wait()
        try: written=[f.result() for f in jobs]
        finally: stop.set()
        read_times,ram=read.result()
    wall=time.monotonic()-start;c1=usage();i1=io()
    total,valid=db.execute(f"select count(*),count(*) filter(where sha256(body)=h and octet_length(body)=3200) from {name}").fetchone()
    assert total==valid==ROWS
    wal=db.execute("select pg_wal_lsn_diff(pg_current_wal_insert_lsn(),%s::pg_lsn)",(before,)).fetchone()[0]
    delta={dev:{k:v-i0.get(dev,{}).get(k,0) for k,v in d.items() if v!=i0.get(dev,{}).get(k,0)} for dev,d in i1.items()}
    lat=[v for l,_ in written for v in l]
    return dict(writers=clients,concurrent_reader=1,rows=ROWS,body_bytes=ROWS*3200,restore_verified=valid,
                batch_windows=BATCH,transactions=len(lat),reoffered=sum(r for _,r in written),wall_s=round(wall,3),
                windows_s=round(ROWS/wall,1),commit_p95_ms=perc(lat,.95),commit_p99_ms=perc(lat,.99),
                state_p95_ms=perc(read_times,.95),state_p99_ms=perc(read_times,.99),reader_samples=len(read_times),
                cpu_cores_cgroup=round((c1-c0)/1e6/wall,3),ram_cgroup_bytes_with_cache=ram,wal_bytes=int(wal),
                cgroup_io_delta_by_device={dev:v for dev,v in delta.items() if v})


if __name__=="__main__":
    with conn() as db:
        assert db.execute("select inet_server_addr() is null").fetchone()[0]
        for clients in (1,2,4,8):
            print(json.dumps(run(db,clients),sort_keys=True),flush=True)
