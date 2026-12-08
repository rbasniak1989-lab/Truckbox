"""Premissas de 24 h/dia e 30 dias/mês. Saída CSV, custos ilustrativos em USD."""
import csv
import math
import sys

DAY = 86400
MONTH = DAY * 30
HOT = 1200
RAW = 2000
HOT_DAYS = 30
RAW_DAYS = 180
SCENARIOS = (1, 5, 10, 25, 50, 100)


def edge_overage(calls):
    return 2 * math.ceil(max(0, calls - 2_000_000) / 1_000_000)


def scenario(n):
    flow = n / 10
    hot_bytes = HOT * flow * DAY * HOT_DAYS
    raw_bytes = RAW * flow * DAY * RAW_DAYS
    hot_disk = 1 + 1.5 * hot_bytes / 1e9
    cold_disk = 1.1 * raw_bytes / 1e9
    calls_b = round(n * MONTH * (1/10 + 1/10 + 1/300))
    calls_a = round(n * MONTH * (1/10 + 1/5 + 1/5 + 1/30))
    disk_a = 1 + n * 1.5 * (2622/10 + 456/5) * DAY * 180 / 1e9
    a = 50 + edge_overage(calls_a) + 0.125 * max(0, disk_a - 8)
    b = 50 + edge_overage(calls_b) + 0.125 * max(0, hot_disk - 8) + 0.0213 * max(0, cold_disk - 100)
    c = 135 + 0.08 * hot_disk + 0.015 * cold_disk
    raw_manifests = n / 300
    rollups = n * (1/60 + 1/3600 + 1/DAY)
    return {
        "trucks": n, "live_windows_s": flow, "raw_chunks_s": raw_manifests,
        "sql_tx_s": 2*flow + raw_manifests + rollups,
        "sql_row_mutations_s": flow * (6 + 1/6) + raw_manifests + rollups,
        "input_mb_day": flow * (RAW+HOT) * DAY/1e6,
        "input_gb_month": flow * (RAW+HOT) * MONTH/1e9,
        "avg_uplink_kbit_s": flow*(RAW+HOT)*8/1000,
        "hot_provisioned_gb": hot_disk, "raw_provisioned_gb": cold_disk,
        "active_cpu_ms_s": flow*5 + n/5*1.5,
        "wal_kb_s": flow*3600/1000,
        "disk_writes_kb_s": flow*(3600+2400)/1000,
        "disk_read_miss_kb_s": n/5*0.10*8192/1000,
        "peak_windows_s": 4*flow, "gate_sustained_windows_s": 8*flow,
        "edge_invocations_b": calls_b, "A_cloud_usd": a, "B_cloud_usd": b, "C_cloud_usd": c,
        "B_cloud_per_truck_usd": b/n, "B_operating_usd": b+100+0.30*n,
    }


if __name__ == "__main__":
    rows = [scenario(n) for n in SCENARIOS]
    writer = csv.DictWriter(sys.stdout, fieldnames=rows[0], lineterminator="\n")
    writer.writeheader()
    writer.writerows({k: round(v, 6) for k, v in row.items()} for row in rows)
