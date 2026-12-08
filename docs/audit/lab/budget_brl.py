"""Orçamento mensal de infraestrutura TruckBox. Comandos e unidades em COST_ANALYSIS.md."""
import argparse
import csv
import json
import math
from decimal import Decimal, ROUND_CEILING
from pathlib import Path


HERE = Path(__file__).resolve().parent
DAY = 86_400
MILLION = 1_000_000
GB = 1_000_000_000


def cents(value):
    return float(Decimal(str(value)).quantize(Decimal("0.01"), rounding=ROUND_CEILING))


def increment(amount, included, unit, price):
    return math.ceil(max(0, amount - included) / unit) * price


def workload(n, arch, p, s):
    per_day = DAY / p["window_seconds"]
    windows = n * per_day
    ratio_gps = p["window_seconds"] / p["position_seconds"]
    ratio_health = p["window_seconds"] / p["health_seconds"]
    ratio_manifest = p["window_seconds"] / p["object_seconds"]
    items = 1 + ratio_gps + ratio_health + ratio_manifest
    receipts = windows * items * p["receipt_days"] * p["receipt_bytes"] * s["receipt_slack"] / GB
    business = n * p["business_gb_per_truck"]
    hot = windows * p["hot_window_bytes"] * p["hot_days"] * 1.5 / GB
    if arch == "A":
        hot = windows * (p["a_telemetry_bytes"] + ratio_gps*p["a_position_bytes"]) * p["raw_days"] * 1.5 / GB
    pg = 1 + hot + receipts + business
    raw = windows * p["raw_window_bytes"] * p["raw_days"] * 1.1 / GB
    segments = windows * p["segment_window_bytes"] * p["season_days"] * 1.1 / GB
    aggregates = n * (1440+24+2) * p["aggregate_minute_bytes"] * p["season_days"] * 1.1 / GB
    objects = raw + segments + aggregates
    delta_per_day = windows * (p["hot_window_bytes"] + items*p["receipt_bytes"]) * 1.5 / GB
    if arch == "A":
        delta_per_day = windows * (p["a_telemetry_bytes"] + ratio_gps*p["a_position_bytes"]
                                   + items*p["receipt_bytes"]) * 1.5 / GB
    archive = objects + 2*pg + p["archive_increment_days"]*delta_per_day
    days = s.get("days",p["days"])
    exports = int(days * DAY / 300)
    writes = windows*ratio_manifest*days + exports + n*days + 4
    reads = 3*writes + n*days*50 + (archive*GB/65536 if s["restore_extra_gb"] else 0)
    screen_polls = n*s["screen_h_day"]*3600*days / (5 if arch=="A" else 10)
    # A mantém GPS e IA como chamadas distintas. B/C agrupam sinais no envio live de 10 s.
    api_per_month = windows*days*(1+ratio_manifest) + screen_polls + n*p["business_ops_truck_month"]*days/30
    if arch == "A":
        api_per_month += windows*days*ratio_gps + n*s["screen_h_day"]*3600*days/30
    overdue = n*per_day*s["backlog_days"]
    replay_posts = n*math.ceil(per_day*s["backlog_days"]/24) + math.ceil(overdue*ratio_manifest)
    posts = math.ceil((api_per_month+replay_posts)*(1+s["retry"]) + exports)
    upload = windows*days*(p["hot_window_bytes"]+p["raw_window_bytes"])/GB
    # Quatro bases transferidas/mês, duas retidas. A proteção externa inclui o bruto novo.
    view_bytes = p["wide_read_bytes"] if arch=="A" else p["state_read_bytes"]
    client_gb = (screen_polls*view_bytes + (posts-screen_polls)*p["ack_bytes"])/GB
    egress = (4*pg + delta_per_day*days + windows*days*(p["raw_window_bytes"]+p["segment_window_bytes"])/GB
              + n*(1440+24+2)*days*p["aggregate_minute_bytes"]/GB + client_gb
              + n*p["other_egress_gb_per_truck"] + s["restore_extra_gb"])
    return dict(pg=pg, objects=objects, archive=archive, receipts=receipts, writes=writes, reads=reads,
                posts=posts, replay_posts=replay_posts, overdue=overdue, upload=upload, egress=egress,
                exports=exports, raw=raw, segments=segments, aggregates=aggregates)


def quote(n, arch, profile, p, shared=True):
    """Devolver linhas monetárias e quantidades. Um único projeto compartilhado em A/B."""
    if not 1 <= n <= 100:
        raise ValueError("O modelo cobre de 1 a 100 veículos")
    s = p["profiles"][profile]
    w = workload(n, arch, p, s)
    ca_calls = s["ca_calls"] if shared else 0
    ca_disk = p["ca_normal_gb"] if shared else 0
    ca_egress = s["ca_egress_gb"] if shared else 0
    usd = {}
    brl = {"dominio": p["domain_brl"], "monitor_smtp": p["alert_smtp_brl"]}
    if arch in ("A","B"):
        usd["supabase"] = p["pg_plan_usd"]
        usd["compute_extra"] = next(cost for upto,cost in p["pg_compute_extra_usd_by_max_trucks"] if n<=upto)
        provisioned = math.ceil((w["pg"]+ca_disk)/(1-p["disk_free_fraction"]))
        usd["disco"] = max(0,provisioned-p["pg_included_gb"])*p["pg_extra_gb_usd"]
        combined_objects = w["objects"] + (p["ca_primary_objects_gb"] if shared else 0)
        usd["objetos_primarios"] = max(0,combined_objects-p["pg_storage_included_gb"])*p["pg_storage_extra_usd_gb"]
        usd["edge"] = increment(w["posts"]+ca_calls,p["edge_included_calls"],MILLION,p["edge_extra_usd_million"])
        usd["egress"] = max(0,w["egress"]+ca_egress-p["pg_egress_included_gb"])*p["pg_egress_extra_usd_gb"]
        if arch=="A":
            usd["vercel"] = p["vercel_usd"]
    elif arch=="C":
        _, nodes, price, gb_per_node = next(t for t in p["self_host_nodes_by_max_trucks"] if n<=t[0])
        needed_pairs = math.ceil((w["pg"]+w["objects"])/((1-p["disk_free_fraction"])*gb_per_node))
        brl["nos_replicados"] = max(nodes,2*needed_pairs)*price
        brl["dns_failover"] = p["self_host_routing_brl"]
    else:
        raise ValueError(arch)
    usd["worker_estatico_exportador"] = p["workers_base_usd"]
    # Static Assets não consome execução dinâmica. Somente C encaminha a API por esse worker.
    dynamic = w["exports"] + (w["posts"]-w["exports"] if arch=="C" else 0)
    cpu = w["exports"]*p["worker_cpu_ms_export"] + (dynamic-w["exports"])*p["worker_cpu_ms_call"]
    usd["worker_excesso"] = (max(0,dynamic-p["workers_included_requests"])*0.30/MILLION
                             + max(0,cpu-p["workers_included_cpu_ms"])*0.02/MILLION)
    usd["copia_gb"] = increment(w["archive"],p["external_free_gb"],1,p["external_gb_usd"])
    usd["copia_ops"] = (increment(w["writes"],p["external_free_a"],MILLION,p["external_a_usd_million"])
                        + increment(w["reads"],p["external_free_b"],MILLION,p["external_b_usd_million"]))
    usd["restore"] = s["restore_usd"]
    here = sum(x["usd_per_thousand"]*x["monthly_units_per_truck"]/1000 for x in p["here_classes"])
    usd["here"] = max(p["here_monthly_min_usd"],n*here*s["here_multiplier"]*s.get("days",p["days"])/30)
    return usd,brl,w


def cost(usd, brl, exchange, p):
    landed = exchange*(1+p["spread"])*(1+p["tax"])
    return cents((sum(usd.values())*landed+sum(brl.values()))*(1+p["reserve"]))


def evaluate(n, arch, profile, fx, p):
    usd,brl,w = quote(n,arch,profile,p)
    total = cost(usd,brl,fx,p)
    previous = cost(*quote(n-1,arch,profile,p)[:2],fx,p) if n>1 else 0
    standalone = cost(*quote(n,arch,profile,p,shared=False)[:2],fx,p)
    return dict(arquitetura=arch,perfil=profile,caminhoes=n,cambio=fx,usd=round(sum(usd.values()),6),
                brl_local=round(sum(brl.values()),4),total_brl=total,por_caminhao_brl=round(total/n,4),
                marginal_brl=round(total-previous,2),margem_teto_frota_brl=round(n*p["limit_brl_per_truck"]-total,2),
                margem_teto_unit_brl=round(p["limit_brl_per_truck"]-total/n,4),
                margem_meta_frota_brl=round(n*p["goal_brl_per_truck"]-total,2),
                faixa="meta" if total<=n*p["goal_brl_per_truck"] else "reserva" if total<=n*p["limit_brl_per_truck"] else "excede",
                custo_tb_sozinho_brl=standalone,pressao_ca_compartilhada_brl=round(total-standalone,2),
                chamadas=w["posts"],backlog_janelas=int(w["overdue"]),posts_historico=int(w["replay_posts"]),
                entrada_gb=round(w["upload"],5),pg_gb=round(w["pg"],5),recibos_gb=round(w["receipts"],5),
                objetos_primarios_gb=round(w["objects"],5),backup_independente_gb=round(w["archive"],5),
                saida_primaria_gb=round(w["egress"],5))


def five_options(p):
    """Variantes para decisão comercial. Demais serviços e garantias seguem no custo."""
    options = [("B compartilhada","B",0),("B com worker adicional","B",10),
               ("B com segundo Micro","B",10),("B com segunda organização","B",25),
               ("B com PITR de 7 dias","B",100),("B sem franquia R2 disponível","B",0),
               ("C por preço de lista","C",0),("C se renovação for garantida","C",0)]
    for name,arch,extra in options:
        settings = p
        if name=="B sem franquia R2 disponível":
            settings={**p,"external_free_gb":0,"external_free_a":0,"external_free_b":0}
        if name=="C se renovação for garantida":
            settings={**p,"self_host_nodes_by_max_trucks":[[5,2,63.92,70]]}
        for profile in p["profiles"]:
            usd,brl,_=quote(5,arch,profile,settings)
            usd["opcional"]=extra
            stress={**p,"spread":0.05,"tax":0.15}
            yield dict(variante=name,perfil=profile,normal_brl=cost(usd,brl,p["reference_fx"],p),
                       estresse_brl=cost(usd,brl,6.5,stress),usd=round(sum(usd.values()),6),
                       brl=round(sum(brl.values()),4),here_usd=usd["here"])


def main():
    args=argparse.ArgumentParser(description=__doc__)
    args.add_argument("--params",type=Path,default=HERE/"budget-inputs.json")
    args.add_argument("--csv",type=Path,required=True)
    args.add_argument("--options",type=Path)
    args.add_argument("--xlsx",type=Path)
    opts=args.parse_args()
    p=json.loads(opts.params.read_text())
    rows=[evaluate(n,a,s,fx,p) for a in "ABC" for s in p["profiles"] for n in p["fleet_sizes"] for fx in p["fx_points"]]
    with opts.csv.open("w",newline="") as f:
        w=csv.DictWriter(f,fieldnames=rows[0],lineterminator="\n")
        w.writeheader()
        w.writerows(rows)
    if opts.options:
        variants=list(five_options(p))
        with opts.options.open("w",newline="") as f:
            w=csv.DictWriter(f,fieldnames=variants[0],lineterminator="\n")
            w.writeheader()
            w.writerows(variants)
    if opts.xlsx:
        from budget_workbook import save
        save(opts.xlsx,p,rows)


if __name__=="__main__":
    main()
