"""Compara modelos em PostgreSQL descartável. O runner aceita somente seu socket privado."""
import hashlib
import json
import math
import os
import re
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import psycopg

SOCKET = sys.argv[1]
if not re.fullmatch(r"/tmp/truckbox-load\.[\w-]+/socket", SOCKET):
    raise SystemExit("Use lab/run.sh weekly_pg em um cluster local recém-criado.")
PACE_SECONDS = int(os.environ.get("TB_AUDIT_PACED_SECONDS", "30"))
if not 10 <= PACE_SECONDS <= 86400 or PACE_SECONDS%10:
    raise SystemExit("Duração entre 10 e 86400 segundos, múltiplo de dez")


def connect():
    return psycopg.connect(host=SOCKET, port=55439, dbname="postgres", autocommit=True)


def one(db, q, args=None):
    return db.execute(q, args).fetchone()[0]


def sizes(db, table):
    d, i = db.execute("select pg_table_size(%s::regclass),pg_indexes_size(%s::regclass)", (table, table)).fetchone()
    return {"data_bytes": d, "index_bytes": i, "total_bytes": d+i}


def measure(db, fn):
    since = one(db, "select pg_current_wal_insert_lsn()::text")
    t = time.perf_counter()
    fn()
    return dict(wall_s=round(time.perf_counter()-t, 4),
                wal_bytes=int(one(db, "select pg_wal_lsn_diff(pg_current_wal_insert_lsn(),%s::pg_lsn)", (since,))))


def pctl(samples, p):
    return round(sorted(samples)[math.ceil(len(samples)*p)-1], 3)


def emit(suite, **values):
    print(json.dumps(dict(suite=suite, **values), sort_keys=True), flush=True)


def projections(db):
    db.execute("""create unlogged table f as
       select t%2 as fleet,t,1 as boot,s,(s-1)/240 as day,
          ((s-1)/120)%2 as ignition, (s-1)/30 as state_group,
          jsonb_build_object('odometer',s*11,'ignition',((s-1)/120)%2,'fuel',s/6,
          'torque',s%61,'viscous',s%7,'temp',65+s%19,'wire',md5((s+t)::text)||md5((s*t)::text),
          'quality',case when s%50=0 then 'uptime' else 'gnss' end) as raw
       from generate_series(1,3)t cross join generate_series(1,8400)s""")
    for name,wide in (("wide",True),("narrow",False)):
        db.execute(f"""create table {name}(fleet int,t int,boot int,s int,day int,raw jsonb,
                    {"indexed_copy jsonb, captured_day int," if wide else ""}
                    primary key(fleet,t,boot,s))""")
        db.execute(f"create index on {name}(fleet,t,day,s)")
        if wide:
            db.execute("create index on wide(t,captured_day)")
            db.execute("create index on wide using gin(indexed_copy)")
        db.execute(f"create table state_{name}(t int primary key, state_group int)")
        def write():
            extra = ",raw,day" if wide else ""
            db.execute(f"insert into {name} select fleet,t,boot,s,day,raw{extra} from f order by s,t")
            db.execute(f"""do $body$ declare r record; begin for r in select t,state_group from f order by s,t loop
                 insert into state_{name} values(r.t,r.state_group) on conflict(t) do update
                 set state_group=excluded.state_group {"where state_narrow.state_group is distinct from excluded.state_group" if not wide else ""};
                 end loop; end $body$""")
        result=measure(db,write)
        # Mesmo predicado, medido pela estatística real da relação, inclusive atualizações HOT.
        db.execute("select pg_stat_force_next_flush()")
        count=one(db,"select n_tup_upd from pg_stat_user_tables where relname=%s",("state_"+name,))
        db.execute(f"analyze {name}")
        emit("projection",model=name,**result,**sizes(db,name),windows=25200,state_updates=count,
             state_size=sizes(db,"state_"+name))
    assert one(db,"select count(*) from wide full join narrow using(fleet,t,boot,s) where wide.raw is distinct from narrow.raw")==0
    assert one(db,"select count(*) from ((table state_wide except table state_narrow) union all (table state_narrow except table state_wide))d")==0
    for days in (7,14,30):
        tab=f"retention_{days}"
        db.execute(f"create table {tab} (like narrow including indexes)")
        db.execute(f"insert into {tab} select * from narrow where day>=35-%s",(days,))
        db.execute(f"analyze {tab}")
        plan=one(db,f"""explain (analyze,buffers,format json)
             select s,raw from {tab} where fleet=1 and t=1 and day=32 order by s""")[0]
        emit("retention",days=days,rows=one(db,f"select count(*) from {tab}"),**sizes(db,tab),
             same_day_result=plan["Plan"]["Actual Rows"],read_blocks=plan["Plan"]["Shared Read Blocks"],
             hit_blocks=plan["Plan"]["Shared Hit Blocks"],query_ms=plan["Execution Time"])


def ledger(db):
    db.execute("""create unlogged table offers as
        select fleet,t,boot,s,(s-1)/32 as grp,(s-1)%32 as pos,
        sha256(convert_to(raw::text,'UTF8')) as digest from f""")
    db.execute("create table receipt(fleet int,t int,boot int,s int,h bytea,primary key(fleet,t,boot,s))")
    db.execute("""create table sealed(fleet int,t int,boot int,grp int,mask bigint,proof bytea[],
                primary key(fleet,t,boot,grp))""")
    for name, sql in (
        ("receipt","insert into receipt select fleet,t,boot,s,digest from offers where s%127<>0"),
        ("sealed","""insert into sealed select fleet,t,boot,grp,bit_or(case when s%127<>0 then 1::bigint<<pos else 0 end),
                    array_agg(case when s%127<>0 then digest end order by pos)
                    from offers group by fleet,t,boot,grp""")):
        read=measure(db,lambda:db.execute(sql))
        emit("ledger",model=name,rows=one(db,f"select count(*) from {name}"),**sizes(db,name),**read)
    db.execute("create table late_receipt(like receipt including indexes)")
    db.execute("insert into late_receipt select fleet,t,boot,s,digest from offers where s%127=0")
    # Restituição de prova por item mesmo quando a projeção diária está fora do caminho de consulta.
    db.execute("""create view proofs as select o.fleet,o.t,o.boot,o.s,
               case when (b.mask & (1::bigint << o.pos))<>0 then b.proof[1+o.pos] else d.h end h
               from offers o join sealed b using(fleet,t,boot,grp)
               left join late_receipt d using(fleet,t,boot,s)""")
    count=one(db,"select count(*) from proofs p join offers o using(fleet,t,boot,s) where p.h=o.digest")
    assert count==25200
    assert one(db,"select count(*) from proofs where fleet=0 and t=1")==0
    got=one(db,"select h from proofs where t=1 and s=127")
    assert got!=hashlib.sha256(b"modified").digest() and got is not None
    holes=one(db,"select count(*) from late_receipt")
    assert holes==198
    # Política aplicada por PostgreSQL a um leitor que não é dono. A autenticação do serviço é outra camada.
    db.execute("create role fleet_one")
    db.execute("alter table sealed enable row level security")
    db.execute("create policy one_fleet on sealed for select to fleet_one using (fleet=1)")
    db.execute("grant select on sealed to fleet_one")
    db.execute("set role fleet_one")
    assert one(db,"select count(*) from sealed where fleet=0")==0
    assert one(db,"select count(*) from sealed where fleet=1")>0
    db.execute("reset role")
    emit("receipt_replay",confirmed=count,holes_after_base=holes,late_restored=holes,conflict_refused=True,
         cross_tenant_absent=True,postgres_rls_read=True,late_size=sizes(db,"late_receipt"))


def cpu_usage():
    return int(dict(s.split() for s in Path("/sys/fs/cgroup/cpu.stat").read_text().splitlines())["usage_usec"])


def load(db,n,mode):
    # Um contrato para todos os tamanhos. Janelas são independentes, dados financeiros têm chave permanente.
    tab=f"load_{n}_{mode}"
    db.execute(f"""create table {tab}(tenant int, truck int, lane text, seq int, data bytea,
                primary key(tenant,truck,lane,seq))""")
    db.execute(f"create table {tab}_biz(truck int,operation_id int,primary key(truck,operation_id))")
    db.execute(f"create table {tab}_state(truck int primary key, seq int)")
    db.execute(f"insert into {tab}_state select t,0 from generate_series(1,%s)t",(n,))
    paced=mode=="paced"
    virtual=PACE_SECONDS if paced else 86400
    target=round(.8*n,1)
    # 1 dia. Live a 0,1/s/caminhão. Backlog de 1 dia drenado até 8h. O excesso exercita a folga de 2x.
    def cumulative(lane,t):
        end_history=86400 if mode=="accelerated_72h" else 28800
        in_replay=min(t,end_history)
        return {"live":t//10,"hist":3*in_replay//10,"extra":4*in_replay//10+7*(t-in_replay)//10}[lane]
    start=time.monotonic(); cpu_start=cpu_usage()
    lsn=one(db,"select pg_current_wal_insert_lsn()::text")
    def writer(lane):
        steps,nrows,tx,lat,dup=0,0,0,[],0
        with connect() as cx:
            for end in range(1 if paced else 60,virtual+1,1 if paced else 60):
                if paced: time.sleep(max(0,start+end-time.monotonic()))
                high=cumulative(lane,end)
                if high==steps: continue
                t=time.perf_counter()
                with cx.transaction():
                    q=f"""insert into {tab} select mod(t,2),t,%s,s,
                        decode(md5(t::text||':'||s::text||%s),'hex')
                        from generate_series(1,%s::int)t cross join generate_series(%s::int,%s::int)s
                        on conflict do nothing"""
                    args=(lane,lane,n,steps+1,high)
                    nrows+=cx.execute(q,args).rowcount
                    if end%60==0 or paced:
                        assert cx.execute(q,args).rowcount==0
                        dup+=(high-steps)*n
                    if lane=="live":
                        cx.execute(f"update {tab}_state set seq=%s",(high,))
                        if end%600==0:
                            cx.execute(f"""insert into {tab}_biz select t,%s from generate_series(1,%s)t
                                        on conflict do nothing""",(end//600,n))
                lat.append((time.perf_counter()-t)*1000);tx+=1;steps=high
        return lane,nrows,lat,dup,tx
    def reader():
        v=[]
        with connect() as cx:
            for end in range(1 if paced else 60,virtual+1,1 if paced else 60):
                if paced: time.sleep(max(0,start+end-time.monotonic()))
                t=time.perf_counter()
                cx.execute(f"select seq from {tab}_state where truck=1").fetchone()
                v.append((time.perf_counter()-t)*1000)
        return v
    with ThreadPoolExecutor(max_workers=4) as pool:
        workers=[pool.submit(writer,lane) for lane in ("live","hist","extra")]
        reads=pool.submit(reader)
        results=[job.result() for job in workers];read=reads.result()
    wall=time.monotonic()-start
    cpu_core=(cpu_usage()-cpu_start)/1e6/wall
    rows=sum(x[1] for x in results)
    assert rows==int(virtual*.8+1e-7)*n and one(db,f"select count(*) from {tab}")==rows
    assert one(db,f"select count(*) from {tab}_biz")==n*(virtual//600)
    stream={lane:dict(rows=r,p95_commit_ms=pctl(l,.95),p99_commit_ms=pctl(l,.99),
                      reoffered=dups,transactions=tx) for lane,r,l,dups,tx in results}
    emit("load",n=n,mode=mode,target_wps=target,virtual_s=virtual,wall_s=round(wall,3),windows=rows,
         processed_wps=round(rows/wall,2),cpu_cores_cgroup=round(cpu_core,3),streams=stream,
         state_p95_ms=pctl(read,.95),state_p99_ms=pctl(read,.99),max_client_connections=5,
         wal_bytes=int(one(db,"select pg_wal_lsn_diff(pg_current_wal_insert_lsn(),%s::pg_lsn)",(lsn,))),
         business=one(db,f"select count(*) from {tab}_biz"),**sizes(db,tab))


def main():
    with connect() as db:
        assert one(db,"select inet_server_addr() is null")
        emit("host",postgres=one(db,"show server_version"),fsync=one(db,"show fsync"),
             cpu_max=Path("/sys/fs/cgroup/cpu.max").read_text().strip(),
             ram_limit_bytes=Path("/sys/fs/cgroup/memory.max").read_text().strip(),
             full_page_writes=one(db,"show full_page_writes"),synchronous_commit=one(db,"show synchronous_commit"))
        projections(db)
        ledger(db)
        for n in (3,5,10):
            for mode in (("accelerated","accelerated_72h","paced") if n==3 else ("paced",)):
                load(db,n,mode)


if __name__=="__main__":
    main()
