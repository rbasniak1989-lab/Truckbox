"""Arquivo versionado de laboratório. Somente dados sintéticos e diretórios temporários."""
import argparse
import base64
import hashlib
import io
import json
import math
import random
import shutil
import statistics
import tempfile
import time
from collections import defaultdict
from datetime import date, timedelta
from pathlib import Path

import pyarrow as pa
import pyarrow.parquet as pq
import zstandard as zstd

BASE_MS = 1767571200000  # Segunda-feira 2026-01-05 UTC
BLOCKS = {"w1708v1": (2, 256), "p1708v1": (3, 128), "fan1708v1": (1, 64)}
SIGNALS = ("w1708v1", "w183", "p1708v1", "fan1708v1")
NUMS = ("truck", "boot", "seq", "rev", "trip", "captured_ms", "arrived_ms", "mono_ms",
        "lon_e7", "lat_e7", "direction", "gps_error_m", "mid", "fuel_ticks", "odo_m",
        "rate_ul", "covered_ms", "age_250_ms", "rpm", "pedal", "torque", "temp", "pid155",
        "ignition", "pid250_raw", "pid183_raw")
STRINGS = ("tenant", "clock", "decoder", "raw_extra")
SIGNAL_TYPES = {k: pa.struct([("h", pa.list_(pa.int64())), ("data", pa.binary())]) for k in BLOCKS}
SIGNAL_TYPES["w183"] = pa.list_(pa.list_(pa.int64()))
SCHEMA = pa.schema([(s, pa.string()) for s in STRINGS] + [(s, pa.int64()) for s in NUMS]
                   + [(s, SIGNAL_TYPES[s]) for s in SIGNALS])
PROJECTED = ["tenant","truck","boot","seq","rev","trip","captured_ms","clock","lon_e7","lat_e7",
             "direction","gps_error_m","mid","fuel_ticks","odo_m","rate_ul","covered_ms",
             "age_250_ms","pid155","rpm","torque","pedal","temp","ignition"]


def canonical(data):
    return json.dumps(data, separators=(",", ":"), sort_keys=True, ensure_ascii=True).encode()


def sha(data):
    return hashlib.sha256(data).hexdigest()


def verify(data, expected):
    if sha(data) != expected:
        raise ValueError("Objeto diverge do manifesto")


def key(r):
    return (r["tenant"],r["truck"],r["boot"],r["seq"])


def typed(row):
    out = dict(row)
    for name in BLOCKS:
        v = out.get(name)
        if v is not None:
            binary = base64.b64decode(v[-1], validate=True)
            if base64.b64encode(binary).decode()!=v[-1] or len(v)-1!=BLOCKS[name][0]:
                raise ValueError("Vetor fora do contrato ensaiado")
            out[name] = {"h":v[:-1], "data":binary}
    return out


def wire(row):
    for name in BLOCKS:
        v=row.get(name)
        if v is not None:
            row[name]=[*v["h"],base64.b64encode(v["data"]).decode()]
    return row


def make_block(name, seq, truck, diag):
    heads,size=BLOCKS[name]
    rng=random.Random(truck*100_000+seq*19+size)
    buf=bytearray((i*7+truck*3)%256 for i in range(size))
    for i in rng.sample(range(size), size if diag else max(2,size//7)):
        buf[i]=rng.randrange(256)
    return [*([1,seq,truck][:heads]),base64.b64encode(buf).decode()]


def event(truck,day,slot):
    evening=slot>=8520
    pos=(slot-8520 if evening else 120+slot)
    trip=day+int(evening)
    phase=120+slot-8520 if evening else slot
    serial=day*240+phase+1
    boot=1+day//12
    seq=(day%12)*240+phase+1
    t=BASE_MS+(day*8640+slot)*10000
    direction=1 if trip%2 else -1
    x=pos if direction==1 else 239-pos
    ignition=int(15<=pos<225)
    diagnostic=serial%41==0
    active=serial%2==0
    rpm=(700+(serial*7)%950)*ignition
    ticks=70000+truck*1000+serial//6
    confidence="BOOT_UPTIME_ONLY" if serial%337==0 else "GNSS"
    row=dict(tenant="frotaa" if truck<3 else "frotab",truck=truck,boot=boot,seq=seq,rev=1,trip=trip,
             captured_ms=t if confidence=="GNSS" else None,arrived_ms=t+1000,mono_ms=seq*10000,
             clock=confidence,decoder="fixture-1",lon_e7=1000*x,lat_e7=1000*truck,
             direction=direction,gps_error_m=80 if serial%251==0 else 4,mid=128,
             fuel_ticks=ticks,odo_m=serial*11,rate_ul=72000*ignition+(serial%17 if ignition else 0),
             covered_ms=0 if serial%71==0 else 10000,age_250_ms=(serial%7)*1000,
             rpm=rpm,pedal=(serial%60)*ignition,torque=(serial%93)*ignition,temp=70+serial%19,
             pid155=(pos//17)%3,ignition=ignition,pid250_raw=ticks,pid183_raw=rpm//11,
             raw_extra='{"future":[]}' if diagnostic else None)
    for name in BLOCKS:
        row[name]=make_block(name,serial,truck,diagnostic) if active==(name!="p1708v1") else None
    row["w183"]=[[seq,t,row["rate_ul"],row["covered_ms"],4,200,700,serial*72000,
                  seq*10000-100,ticks,128,1,serial*70000,seq*9980]] if active else None
    return row


def encode(path,fmt,rows,schema=SCHEMA):
    if fmt=="parquet_zstd":
        table=pa.Table.from_pylist([typed(r) for r in rows],schema=schema)
        pq.write_table(table,path,compression="zstd",compression_level=3,row_group_size=128,
                       use_dictionary=True,write_statistics=True)
    else:
        body=b"".join(canonical(r)+b"\n" for r in rows)
        path.write_bytes(zstd.ZstdCompressor(level=3).compress(body) if fmt=="jsonl_zstd" else body)


class Counted(io.BufferedReader):
    def __init__(self,path):
        super().__init__(io.FileIO(path,"rb"))
        self.transferred=0

    def read(self,size=-1):
        buf=super().read(size)
        self.transferred+=len(buf)
        return buf


def decode(path,fmt,columns=None):
    with Counted(path) as f:
        if fmt=="parquet_zstd":
            out=pq.ParquetFile(f).read(columns=columns,use_threads=False).to_pylist()
            if not columns:
                out=[wire(r) for r in out]
        else:
            b=f.read()
            if fmt=="jsonl_zstd":
                b=zstd.ZstdDecompressor().decompress(b)
            out=[json.loads(line) for line in b.splitlines()]
            if columns:
                out=[{c:r[c] for c in columns} for r in out]
        return out,f.transferred


def resolved(rows):
    by_key={}
    for r in rows:
        k=key(r)
        old=by_key.get(k)
        if old is None or old["rev"]<r["rev"]:
            by_key[k]=r
        elif r["rev"]==old["rev"] and old!=r:
            raise ValueError("Mesmo fato e revisão com conteúdos divergentes")
    return by_key


def passage(rows,truck,trip,direction):
    # Linha sintética ortogonal aos dois meridianos. Excluir outra frota, sentido e alta incerteza.
    scoped=resolved(r for r in rows if r["tenant"]=="frotaa" and r["truck"]==truck
                    and r["trip"]==trip and r["direction"]==direction)
    route=sorted((r for r in scoped.values() if r["clock"]=="GNSS" and r["gps_error_m"]<=10
                  and abs(r["lat_e7"]-truck*1000)<=400 and 80000<=r["lon_e7"]<=160000),
                 key=lambda r:r["captured_ms"])
    a,b=route[0],route[-1]
    assert {a["lon_e7"],b["lon_e7"]}=={80000,160000} and a["mid"]==b["mid"]
    return dict(trip=trip,direction=direction,frames=len(route),delta_ticks=b["fuel_ticks"]-a["fuel_ticks"],
                odometer_m=b["odo_m"]-a["odo_m"],estimated_ul=sum(r["rate_ul"] for r in route[1:] if r["covered_ms"]),
                covered_ms=sum(r["covered_ms"] for r in route[1:]),pid155_transitions=sum(
                    x["pid155"]!=y["pid155"] for x,y in zip(route,route[1:])),
                max_torque=max(r["torque"] for r in route),max_temp=max(r["temp"] for r in route),
                pedal_sum=sum(r["pedal"] for r in route),max_rpm=max(r["rpm"] for r in route),
                sample_span_ms=b["captured_ms"]-a["captured_ms"])


def parts(n_days):
    for truck in (1,2,3):
        for day in range(n_days):
            rows=[event(truck,day,s) for s in (*range(120),*range(8520,8640))]
            yield truck,day,rows


def io_counters():
    with open("/proc/self/io") as f:
        return {k:int(v) for k,v in (line.split(":") for line in f)}


def bench(fmt,root,days):
    folder=root/fmt
    offsite=root/(fmt+"-copia")
    folder.mkdir(); offsite.mkdir()
    catalog=[]; truth=[]; manifests=defaultdict(list); missing=[]; late=[]; sizes=[]
    cpu=0.; wall=0.; io_write=0
    for truck,day,batch in parts(days):
        # Dia 6 termina no domingo. Fato tardio e correção chegam depois do fechamento.
        pending=[]
        if truck==1 and day==6:
            late.append(dict(batch[-10],arrived_ms=batch[-10]["arrived_ms"]+48*3600000))
            pending.append(key(batch[-10]))
            corrected=dict(batch[-20],rev=2,torque=111,pid155=247,arrived_ms=batch[-20]["arrived_ms"]+49*3600000)
            late.extend([corrected,dict(corrected)])
        truth.extend(r for r in batch if key(r) not in pending)
        missing.extend(pending)
        rows=[r for r in batch if key(r) not in pending]
        for bucket in ("capture","arrival"):
            chosen=[r for r in rows if (r["captured_ms"] is not None)==(bucket=="capture")]
            if not chosen:continue
            name=f"{truck}-{day}-{bucket}.{fmt}"
            p=folder/name
            t,c,io0=time.perf_counter(),time.process_time(),io_counters()
            encode(p,fmt,chosen)
            wall+=time.perf_counter()-t;cpu+=time.process_time()-c
            io_write+=io_counters()["write_bytes"]-io0["write_bytes"]
            record=dict(name=name,tenant=chosen[0]["tenant"],truck=truck,day=day,bucket=bucket,
                        count=len(chosen),digest=sha(p.read_bytes()),seq_lo=min(r["seq"] for r in chosen),
                        seq_hi=max(r["seq"] for r in chosen),bytes=p.stat().st_size)
            catalog.append(record);manifests[(truck,day//7)].append(record);sizes.append(record["bytes"])
    assert len(missing)==1 and len(late)==3
    # A semana v1 se mantém byte a byte. O catálogo v2 referencia um objeto delta novo.
    day=6;delta=folder/("1-6-delta."+fmt)
    stamp=time.perf_counter();c=time.process_time()
    encode(delta,fmt,late);wall+=time.perf_counter()-stamp;cpu+=time.process_time()-c
    delta_rec=dict(name=delta.name,tenant="frotaa",truck=1,day=day,bucket="delta",count=3,
                   digest=sha(delta.read_bytes()),seq_lo=min(r["seq"] for r in late),seq_hi=max(r["seq"] for r in late),
                   bytes=delta.stat().st_size)
    manifest_bytes=0
    for (truck,week),entries in manifests.items():
        p=folder/f"manifest-{truck}-{week}-v1.json"
        obj=dict(version=1,week_utc=str(date(2026,1,5)+timedelta(weeks=week)),
                 objects=entries,known_gaps=missing if (truck,week)==(1,0) else [])
        p.write_bytes(canonical(obj));manifest_bytes+=p.stat().st_size
        if (truck,week)==(1,0):
            (folder/"manifest-1-0-v2.json").write_bytes(canonical(dict(version=2,base_hash=sha(p.read_bytes()),
                  append=[delta_rec],resolved_gaps=missing)))
            manifest_bytes+=(folder/"manifest-1-0-v2.json").stat().st_size
    catalog.append(delta_rec)
    pinned={p.name:sha(p.read_bytes()) for p in folder.glob("manifest-*")}
    for p in folder.iterdir(): shutil.copyfile(p,offsite/p.name)
    assert all(sha((offsite/name).read_bytes())==h for name,h in pinned.items())
    # Reconstituir a lista a partir dos manifestos copiados, sem depender do catálogo em RAM.
    restored=[]; decoded=[]; decoded_bytes=0;start=time.perf_counter();c=time.process_time()
    for mp in sorted(offsite.glob("*-v1.json")):
        restored.extend(json.loads(mp.read_bytes())["objects"])
    update=json.loads((offsite/"manifest-1-0-v2.json").read_bytes())
    assert update["base_hash"]==pinned["manifest-1-0-v1.json"] and update["resolved_gaps"]
    restored.extend(update["append"])
    for obj in restored:
        p=offsite/obj["name"]
        verify(p.read_bytes(),obj["digest"])
        rows,rd=decode(p,fmt);assert len(rows)==obj["count"]
        decoded.extend(rows);decoded_bytes+=rd
    truth.extend(late)
    assert resolved(truth)==resolved(decoded)
    recovered_cpu=time.process_time()-c;recovered=time.perf_counter()-start
    try: verify(delta.read_bytes()+b"x",delta_rec["digest"])
    except ValueError: pass
    else: raise AssertionError("Objeto corrompido aceito")
    try: resolved([late[1],dict(late[1],torque=112)])
    except ValueError: pass
    else: raise AssertionError("Conflito não detectado")
    # API de trecho lê só duas datas de cada passagem em um veículo e uma frota.
    times=[]; cpu_times=[]; transfers=[]; answers=[]
    for trip in [7,14,21]:
        d=1 if trip%2 else -1
        want=passage(truth,1,trip,d)
        candidates=[o for o in restored if o["tenant"]=="frotaa" and o["truck"]==1
                    and o["bucket"]!="arrival" and o["day"] in (trip-1,trip)]
        for _ in range(5):
            t,c=time.perf_counter(),time.process_time(); rr=[];total=0
            for obj in candidates:
                page,length=decode(offsite/obj["name"],fmt,PROJECTED);rr.extend(page);total+=length
            assert passage(rr,1,trip,d)==want
            times.append((time.perf_counter()-t)*1000);cpu_times.append((time.process_time()-c)*1000);transfers.append(total)
        answers.append(want)
    return dict(origin="generated_fixture_only",format=fmt,days=days,unique=len(resolved(decoded)),data_objects=len(catalog),
                data_bytes=sum(sizes)+delta.stat().st_size,catalog_bytes=manifest_bytes,
                write_cpu_s=round(cpu,4),write_wall_s=round(wall,4),linux_write_bytes_base=io_write,
                decode_requested_bytes=decoded_bytes,restore_verify_cpu_s=round(recovered_cpu,3),
                restore_verify_wall_s=round(recovered,3),geo_p50_ms=round(statistics.median(times),3),
                geo_p95_ms=round(sorted(times)[math.ceil(.95*len(times))-1],3),
                geo_cpu_median_ms=round(statistics.median(cpu_times),3),geo_requested_bytes_median=statistics.median(transfers),
                geo_tests=len(times),passages_checked=len(answers),directions_checked=len({a["direction"] for a in answers}),
                passage_fields_equal=True,arrival_bucket_rows=sum(o["count"] for o in catalog if o["bucket"]=="arrival"),
                facts_equal=True,versions=2,gaps_final=0,corruption_refused=True)


def full_day(root):
    # Arquivo diário denso. Uma consulta abre dez minutos do dia de um veículo.
    rows=[]
    for i in range(8640):
        group,slot=divmod(i,240)
        r=event(1,group,slot if slot<120 else 8520+slot-120)
        r.update(boot=1,seq=i+1,captured_ms=BASE_MS+i*10000 if r["clock"]=="GNSS" else None,
                 arrived_ms=BASE_MS+i*10000+1000,mono_ms=i*10000)
        rows.append(r)
    wanted=[{k:r[k] for k in PROJECTED} for r in rows if 4321<=r["seq"]<=4380]
    for fmt in ("jsonl","jsonl_zstd","parquet_zstd"):
        path=root/("dense-"+fmt)
        t,c=time.perf_counter(),time.process_time(); io0=io_counters()
        encode(path,fmt,rows)
        enc=time.perf_counter()-t; enc_cpu=time.process_time()-c; disk=io_counters()["write_bytes"]-io0["write_bytes"]
        full,_=decode(path,fmt)
        assert full==rows
        times=[]; reads=[]; cpu=[]
        for _ in range(10):
            t,c=time.perf_counter(),time.process_time()
            if fmt=="parquet_zstd":
                with Counted(path) as f:
                    pf=pq.ParquetFile(f)
                    idx=pf.schema.names.index("seq")
                    groups=[g for g in range(pf.num_row_groups) if
                            pf.metadata.row_group(g).column(idx).statistics.min<=4380 and
                            pf.metadata.row_group(g).column(idx).statistics.max>=4321]
                    candidates=pf.read_row_groups(groups,columns=PROJECTED,use_threads=False).to_pylist()
                    size=f.transferred
            else:
                candidates,size=decode(path,fmt,PROJECTED)
            assert [r for r in candidates if 4321<=r["seq"]<=4380]==wanted
            times.append((time.perf_counter()-t)*1000);cpu.append((time.process_time()-c)*1000);reads.append(size)
        print(json.dumps(dict(format=fmt,windows=len(rows),data_bytes=path.stat().st_size,write_wall_s=round(enc,4),
              write_cpu_s=round(enc_cpu,4),linux_write_bytes=disk,query_rows=len(wanted),query_runs=len(times),
              query_p50_ms=round(statistics.median(times),3),query_p95_ms=round(sorted(times)[-1],3),
              query_cpu_median_ms=round(statistics.median(cpu),3),requested_bytes=statistics.median(reads),equal=True)),flush=True)


def compatibility(root):
    def pack(name,rows):
        # Publicar o formato tipado só quando a releitura também preserva tipo e todos os campos.
        if all(set(r)==set(SCHEMA.names) for r in rows):
            candidate=root/(name+".parquet")
            try:
                encode(candidate,"parquet_zstd",rows)
                back,_=decode(candidate,"parquet_zstd")
                if canonical(back)==canonical(rows):
                    return candidate,"parquet_zstd"
            except (ValueError,TypeError,OverflowError):
                pass
        candidate=root/(name+".json.zst")
        encode(candidate,"jsonl_zstd",rows)
        assert canonical(decode(candidate,"jsonl_zstd")[0])==canonical(rows)
        return candidate,"jsonl_zstd"

    sunday=[event(1,6,i) for i in range(8520,8640)]
    monday=[event(1,7,i) for i in range(120)]
    path,used=pack("base",sunday)
    assert used=="parquet_zstd"
    new=dict(sunday[90],rev=2,torque=151,future_signal={"raw":"AAE=","quality":"unknown"})
    delta,used2=pack("delta",[new])
    assert used2=="jsonl_zstd"
    weird=dict(sunday[-1],w183=[[2.5,3]])
    _,used3=pack("schema-evoluido",[weird])
    assert used3=="jsonl_zstd"
    cold,_=decode(path,used);late,_=decode(delta,used2)
    all_rows=cold+late+monday+[monday[0],new]
    answer=passage(all_rows,1,7,1)
    assert answer==passage(sunday+monday+[new],1,7,1) and answer["max_torque"]==151
    assert len(resolved(all_rows))==240
    print(json.dumps(dict(origin="generated_fixture_only",typed_base=used,unknown_signal_format=used2,
              changed_numeric_type_format=used3,hot_and_cold_unique=240,trip_crosses_utc_week=True,
              late_revision_applied_once=True,passage_fields_equal=True)))


def main():
    cli=argparse.ArgumentParser()
    cli.add_argument("--dense-day",action="store_true")
    cli.add_argument("--compat",action="store_true")
    args=cli.parse_args()
    with tempfile.TemporaryDirectory(prefix="truckbox-week-") as temp:
        if args.compat:
            compatibility(Path(temp))
            return
        if args.dense_day:
            full_day(Path(temp))
            return
        for fmt in ("jsonl","jsonl_zstd","parquet_zstd"):
            print(json.dumps(bench(fmt,Path(temp),35),sort_keys=True),flush=True)


if __name__=="__main__":
    main()
