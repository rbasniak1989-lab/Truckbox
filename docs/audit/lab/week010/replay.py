"""Provas duráveis em blocos, extensão de prazo e política de projeção estacionada. Só usa dados gerados."""
import hashlib
import json
import sqlite3
import tempfile
from pathlib import Path

DAY=86400
WIDTH=32


def digest(i):
    return hashlib.sha256(f"fixture/{i}".encode()).digest()


def reopen(path):
    con=sqlite3.connect(path)
    con.execute("pragma synchronous=full")
    return con


def classify(con,tenant,truck,boot,lane,seq,h,server_day):
    addr=(tenant,truck,boot,lane,(seq-1)//WIDTH)
    i=(seq-1)%WIDTH
    block=con.execute("select mask,hashes,day from block where (tenant,t,boot,lane,grp)=(?,?,?,?,?)",addr).fetchone()
    delta=con.execute("select h,day from sparse where (tenant,t,boot,lane,grp,i)=(?,?,?,?,?,?)",(*addr,i)).fetchone()
    if delta:
        stored,last=delta
    elif block and block[0] & (1<<i):
        stored,last=block[1][i*32:(i+1)*32],block[2]
    else:
        return "hold"
    if h!=stored:
        return "conflict"
    ext=con.execute("select day from reaffirm where (tenant,t,boot,lane,grp,i)=(?,?,?,?,?,?)",(*addr,i)).fetchone()
    if server_day-max(last,ext[0] if ext else last)>90:
        return "hold"
    # Extensão durável por item reconhecido. Escrever no máximo uma vez por item/dia.
    con.execute("""insert into reaffirm values(?,?,?,?,?,?,?) on conflict(tenant,t,boot,lane,grp,i)
                   do update set day=excluded.day where excluded.day>reaffirm.day""",(*addr,i,server_day))
    return "same"


def blocks(path):
    addr=("frotaa",1,11,"janela",0)
    base=bytearray(WIDTH*32);mask=0
    with reopen(path) as con:
        con.executescript("""
            create table block(tenant,t,boot,lane,grp,mask,hashes blob,day int,primary key(tenant,t,boot,lane,grp));
            create table sparse(tenant,t,boot,lane,grp,i,h blob,day int,primary key(tenant,t,boot,lane,grp,i));
            create table reaffirm(tenant,t,boot,lane,grp,i,day int,primary key(tenant,t,boot,lane,grp,i));
            create table business(tenant,business_id,cents int,primary key(tenant,business_id));
        """)
        for slot in range(WIDTH):
            if slot!=11:
                base[slot*32:(slot+1)*32]=digest(slot+1);mask|=1<<slot
        con.execute("insert into block values(?,?,?,?,?,?,?,?)",(*addr,mask,base,0))
        con.execute("insert into business values('frotaa','viagem-fatura-1',12345)")
    con.close()
    # Somente os meios de prova e o livro financeiro estão disponíveis neste banco reaberto.
    con=reopen(path)
    lookup=lambda seq,day,*args:classify(con,"frotaa",1,11,"janela",seq,args[0] if args else digest(seq),day)
    assert lookup(12,8)=="hold"
    with con:
        con.execute("insert into sparse values(?,?,?,?,?,?,?,?)",(*addr,11,digest(12),8))
        assert lookup(12,9)=="same"
        assert lookup(9,89)=="same"
        assert lookup(9,91)=="same"
        assert lookup(10,90)=="same"
        assert lookup(11,91)=="hold"
        assert lookup(9,91,digest(29))=="conflict"
        for tenant,truck,boot,lane in (("frotab",1,11,"janela"),("frotaa",2,11,"janela"),
                                       ("frotaa",1,12,"janela"),("frotaa",1,11,"gps")):
            assert classify(con,tenant,truck,boot,lane,9,digest(9),91)=="hold"
        assert lookup(9,182)=="hold"
        con.execute("insert into business values('frotaa','viagem-fatura-1',12345) on conflict do nothing")
        assert con.execute("select count(*),sum(cents) from business").fetchone()==(1,12345)
    con.close()
    return dict(slots=WIDTH,late_filled=1,unknown_held=True,day_89_reoffer_extends_across_91=True,
                exact_day_90_accepted=True,inactive_day_91_held=True,late_reoffer_after_91_days_held=True,
                conflict_refused=True,scopes_tested=4,business_count=1,business_sum_preserved=True)


def stationary():
    # 30 min parado. Dez minutos com motor ligado e consumo real apesar do GPS constante.
    facts=[];total=50000
    for i in range(180):
        on=60<=i<120
        if on and i%5==0: total+=1
        facts.append(dict(seq=i,ignition=on,gps=(1,1),ticks=total,rate=95 if on else 0,
                          valid=i!=92,fan=on and 84<=i<106,diagnostic=i==97,voltage_low=i==143))
    fields=("ignition","ticks","rate","valid","fan","diagnostic","voltage_low","gps")
    def view(r): return tuple(r[f] for f in fields)
    emitted={i:view(r) for i,r in enumerate(facts) if not i or i%6==0 or view(r)!=view(facts[i-1])}
    current=None;restored=[]
    for i in range(len(facts)):
        current=emitted.get(i,current);restored.append(current)
    assert restored==[view(r) for r in facts]
    assert all(i in emitted for i in (60,84,92,93,97,98,106,120,143,144))
    return dict(windows=len(facts),cold_full_facts=len(facts),wide_latest_updates=len(facts),
                changed_or_60s_heartbeats=len(emitted),idling_consumption_preserved=(total>50000),
                reconstructed_values_equal=True,gap_and_transitions_preserved=True)


if __name__=="__main__":
    with tempfile.TemporaryDirectory() as tmp:
        print(json.dumps(dict(proofs=blocks(Path(tmp)/"evidence.db"),stationary=stationary()),sort_keys=True))
