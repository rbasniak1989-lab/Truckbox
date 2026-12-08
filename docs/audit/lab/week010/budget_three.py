"""Orçamento parametrizado da revisão 010. Executar com Python 3 a partir de qualquer pasta."""
import argparse
import csv
import json
import math
import sys
from pathlib import Path

LAB=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(LAB))
from budget_brl import GB, MILLION, cost, increment, quote

FILES=LAB.parent/"evidence"
BASE=json.loads((LAB/"budget-inputs.json").read_text())
FX_LIST=[(5,"central"),(5.5,"central"),(6,"central"),(6.5,"central"),(6.5,"estresse")]
ARCHS=("A","B_workers","B_consolidada","C_lista","C_enxuta")
# Preço final BRL de lista por nó, capacidade SSD bruta. Grupos em pares replicados.
NODES=[(5,2,39.90,60),(10,2,79.90,70),(25,2,155.90,200),(50,4,155.90,200),(100,8,155.90,200)]
ARCHIVE_DEFAULT=175  # B/janela de envelope canônico; registro da matriz reduzida mais manifesto, arredondado acima.
ASSUMPTIONS=dict(archive_bytes=ARCHIVE_DEFAULT,cold_slack=.15,overlap_days=2,metadata_bytes=512,
                 query_per_truck_day=4,queries_peak=3,objects_query=3,query_bytes=1_500_000,
                 allowance_ai_actions=100,ai_in=2000,ai_out=400,ai_input_usd_m=1,ai_output_usd_m=4,
                 verifier_brl=8,brl_static_export=29.90,os_wal_gb=12,transfer_brl_gb=0,
                 extra_here_usd=0,overhead_brl=0,second_node_extra_brl=0,small_node_brl=39.90,
                 carry_gb=0)


def amounts(n,a,profile,days_hot=14,config=None,base=None):
    cfg=ASSUMPTIONS if config is None else {**ASSUMPTIONS,**config}
    p={**(base or BASE),"hot_days":days_hot}
    s=p["profiles"][profile]; days=s.get("days",p["days"])
    arch=a[0]
    usd,brl,w=quote(n,arch,profile,p)
    windows=8640*n
    # Classe distinta do bruto de barramento e dos segmentos do modelo 008.
    # Compartilhamento por digest pode baixar este limite, condicionado a identidade comprovada.
    each=cfg["archive_bytes"]*(1+cfg["cold_slack"])
    cold=windows*max(0,p["raw_days"]-days_hot)*each/GB if arch!="A" else 0
    staged=windows*p["hot_window_bytes"]*1.5*cfg["overlap_days"]/GB if arch!="A" else 0
    catalog=n*p["raw_days"]*4*cfg["metadata_bytes"]*1.5/GB if arch!="A" else 0
    pg=w["pg"]+staged+catalog+cfg["carry_gb"]
    primary_objects=w["objects"]+cold
    external=w["archive"]+cold+2*(staged+catalog+cfg["carry_gb"])
    queries=math.ceil(n*days*cfg["query_per_truck_day"]*(cfg["queries_peak"] if profile!="normal" else 1))
    added_puts=n*days*4+math.ceil(n*days/7)*2 if arch!="A" else 0
    reads=w["reads"]+added_puts*2+queries*cfg["objects_query"]
    puts=w["writes"]+added_puts
    # Trânsito primário adicional. Inclui nova exportação, cópia da base e margem de GET/Range por busca.
    moved=(windows*days*each/GB+4*(staged+catalog) if arch!="A" else 0)+4*cfg["carry_gb"]
    out=w["egress"]+moved+queries*cfg["objects_query"]*cfg["query_bytes"]/GB
    usd["copia_gb"]=increment(external,p["external_free_gb"],1,p["external_gb_usd"])
    usd["copia_ops"]=(increment(puts,p["external_free_a"],MILLION,p["external_a_usd_million"])
                      +increment(reads,p["external_free_b"],MILLION,p["external_b_usd_million"]))
    nodes=0
    reserved=math.ceil((pg+p["ca_normal_gb"])/(1-p["disk_free_fraction"]))
    if arch in ("A","B"):
        usd["disco"]=max(0,reserved-p["pg_included_gb"])*p["pg_extra_gb_usd"]
        usd["objetos_primarios"]=max(0,primary_objects+p["ca_primary_objects_gb"]-p["pg_storage_included_gb"])*p["pg_storage_extra_usd_gb"]
        usd["egress"]=max(0,out+s["ca_egress_gb"]-p["pg_egress_included_gb"])*p["pg_egress_extra_usd_gb"]
    if a=="B_consolidada":
        usd.pop("worker_estatico_exportador");usd.pop("worker_excesso")
        brl["host_comercial_exportador_externo"]=cfg["brl_static_export"]
    if arch=="C":
        tiers=NODES if a=="C_enxuta" else p["self_host_nodes_by_max_trucks"]
        _,minimum,price,ssd=next(t for t in tiers if n<=t[0])
        if a=="C_enxuta" and n<=5:
            price=cfg["small_node_brl"]
        usable=ssd*(1-p["disk_free_fraction"])-cfg["os_wal_gb"]
        nodes=max(minimum,2*math.ceil((pg+primary_objects)/usable))
        brl["nos_replicados"]=nodes*price+cfg["second_node_extra_brl"]
        brl["transito"]=out*cfg["transfer_brl_gb"]
        if a=="C_enxuta":
            usd.pop("worker_estatico_exportador");usd.pop("worker_excesso")
            brl["verificador_independente"]=cfg["verifier_brl"]
    intensity={"normal":1,"pico":2,"recuperacao":1.5,"pico_e_desastre":2}[profile]
    actions=math.ceil(n*cfg["allowance_ai_actions"]*intensity*days/30)
    usd["ia"]=actions*(cfg["ai_in"]*cfg["ai_input_usd_m"]+cfg["ai_out"]*cfg["ai_output_usd_m"])/MILLION
    usd["here"]=max(p["here_monthly_min_usd"],usd["here"]+cfg["extra_here_usd"])
    brl["outros"]=cfg["overhead_brl"]
    return usd,brl,dict(pg_gb=pg,cold_gb=cold,objects_gb=primary_objects,backup_gb=external,stage_gb=staged,
                        catalog_gb=catalog,planned_pg_gb=reserved if arch!="C" else 0,nodes=nodes,
                        queries=queries,put=puts,get=math.ceil(reads),egress_gb=out,ai_actions=actions,
                        posts=w["posts"],ledger_gb=w["receipts"],
                        node_free_pct=(100*(1-(cfg["os_wal_gb"]+(pg+primary_objects)/(nodes/2))/ssd) if nodes else None))


def landed(fx,regime):
    return {**BASE,**({"spread":.05,"tax":.15} if regime=="estresse" else {})}


def row(n,a,s,fx,regime,hot=14,cfg=None,base=None):
    usd,brl,w=amounts(n,a,s,hot,cfg,base)
    enc=landed(fx,regime);total=cost(usd,brl,fx,enc)
    before=cost(*amounts(n-1,a,s,hot,cfg,base)[:2],fx,enc) if n>1 else 0
    return dict(arquitetura=a,frota=n,perfil=s,cambio=fx,encargos=regime,dias_quentes=hot,total_brl=total,
                por_caminhao=round(total/n,4),marginal=round(total-before,2),folga_teto=round(70*n-total,2),
                folga_meta=round(50*n-total,2),usd=round(sum(usd.values()),6),brl=round(sum(brl.values()),3),
                **{k:round(v,6) if isinstance(v,float) else v for k,v in w.items()})


def csvfile(path,rows):
    rows=list(rows)
    with path.open("w",newline="") as f:
        writer=csv.DictWriter(f,fieldnames=rows[0],lineterminator="\n");writer.writeheader();writer.writerows(rows)


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--out",type=Path,default=FILES)
    args=cli.parse_args()
    args.out.mkdir(exist_ok=True,parents=True)
    csvfile(args.out/"weekly-budget.csv",(row(n,a,s,fx,reg) for n in BASE["fleet_sizes"] for a in ARCHS
                for s in BASE["profiles"] for fx,reg in FX_LIST))
    csvfile(args.out/"weekly-retention.csv",(row(3,"B_workers",s,6,"central",hot) for hot in (7,14,30) for s in BASE["profiles"]))
    details=[]
    for a in ARCHS:
        for s in BASE["profiles"]:
            usd,brl,_=amounts(3,a,s)
            for unit,items in (("USD",usd),("BRL",brl)):
                details.extend(dict(arquitetura=a,perfil=s,moeda=unit,item=k,valor=round(v,6)) for k,v in items.items())
    csvfile(args.out/"weekly-lines.csv",details)
    tests=[("base",{},{}),("dois_nos_renovacao_condicional",{"small_node_brl":31.92},{}),
           ("sem_franquia_externa",{},{"external_free_gb":0,"external_free_a":0,"external_free_b":0}),
           ("arquivo_4x",{"archive_bytes":4*ARCHIVE_DEFAULT},{}),("ia_10x",{"allowance_ai_actions":1000},{}),
           ("here_minimo_Usd15",{},{ "here_monthly_min_usd":15}),("dominio_2_mais_R20",{"second_node_extra_brl":20},{}),
           ("transito_R050_GB",{"transfer_brl_gb":.50},{}),("verificador_R25",{"verifier_brl":25},{}),
           ("legado_extra_1GB",{"carry_gb":1},{}),("legado_extra_10GB",{"carry_gb":10},{}),
           ("coexistencia_R30",{"overhead_brl":30},{})]
    csvfile(args.out/"weekly-sensitivity.csv",(dict(variacao=tag,**row(3,"C_enxuta",s,fx,reg,14,cfg,{**BASE,**over}))
        for tag,cfg,over in tests for s,fx,reg in (("normal",6,"central"),("pico_e_desastre",6.5,"estresse"))))


if __name__=="__main__":
    main()
