#!/usr/bin/env python3
# 数值回归门禁：读取 data/zones.json 与 regression_baseline.json，对拍收益与改装次数。
# 退出码 0 = 通过；1 = 存在 FAIL（CI 阻断）。
import csv
import json
import math
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASELINE = json.loads((ROOT / "tools" / "regression_baseline.json").read_text(encoding="utf-8"))
ZONES = json.loads((ROOT / "data" / "zones.json").read_text(encoding="utf-8"))["zones"]
REPORT = ROOT / "tools" / "regression_report.csv"
RES = ("alloy", "energy", "data")


def upgrade_cost(level: int):
    """与 config_db._gen_costs 同口径：8000/3200/800 × 1.15^(lv-1)。"""
    k = 1.15 ** (level - 1)
    return (math.ceil(8000 * k), math.ceil(3200 * k), math.ceil(800 * k))


def affordable_upgrades(resources):
    spent = [0, 0, 0]
    count = 0
    for level in range(2, 21):
        cost = upgrade_cost(level)
        if all(spent[i] + cost[i] <= resources[i] for i in range(3)):
            spent = [spent[i] + cost[i] for i in range(3)]
            count += 1
        else:
            break
    return count


def simulate(zone, hours, online, capped, online_mult_bp):
    settled = min(hours, int(zone["offline_cap_hours"])) if capped else hours
    rate = (online_mult_bp / 10000.0) if online else (zone["offline_efficiency_bp"] / 10000.0)
    return {
        r: math.floor(zone[f"base_{r}_per_min"] * 60 * settled * rate + 1e-6)
        for r in RES
    }, settled


def main():
    drift_limit = float(BASELINE["thresholds"]["value_drift_pct"])
    zones = {z["zone_id"]: z for z in ZONES}
    rows = []
    failures = 0

    for zone_id, golden in BASELINE["golden"].items():
        zone = zones.get(zone_id)
        if zone is None:
            rows.append((zone_id, "-", "FAIL", "ZONE_MISSING", ""))
            failures += 1
            continue

        eff = int(zone["offline_efficiency_bp"])
        if eff >= 10000:
            rows.append((zone_id, "-", "FAIL", "OFFLINE_EFFICIENCY_NOT_BELOW_ONLINE", f"{eff}bp"))
            failures += 1
        if int(zone["offline_cap_hours"]) > 12 or int(zone["offline_cap_hours"]) < 8:
            rows.append((zone_id, "-", "FAIL", "RANGE_OFFLINE_CAP", str(zone["offline_cap_hours"])))
            failures += 1

        for sc in BASELINE["scenarios"]:
            key = sc["key"]
            actual, settled = simulate(zone, sc["hours"], sc["online"], sc["cap"], BASELINE["online_mult_bp"])
            ups = affordable_upgrades([actual[r] for r in RES])
            gold = golden[key]
            ok = True

            for r in RES:
                if gold[r] == 0:
                    continue
                drift = abs(actual[r] - gold[r]) / gold[r] * 100.0
                if drift > drift_limit:
                    ok = False
                    failures += 1
                    rows.append((zone_id, key, "FAIL", "VALUE_DRIFT",
                                 f"{r}: actual={actual[r]} golden={gold[r]} drift={drift:.3f}%"))
            if ups < gold["upgrades"]:
                ok = False
                failures += 1
                rows.append((zone_id, key, "FAIL", "PACE_REGRESSION",
                             f"upgrades={ups} < golden={gold['upgrades']}"))
            elif ups < sc["min_upgrades"]:
                ok = False
                failures += 1
                rows.append((zone_id, key, "FAIL", "PACE_BELOW_TARGET",
                             f"upgrades={ups} < target={sc['min_upgrades']}"))
            elif ups > gold["upgrades"]:
                rows.append((zone_id, key, "WARN", "UPGRADE_SURGE",
                             f"upgrades={ups} > golden={gold['upgrades']}"))
            if ok:
                rows.append((zone_id, key, "PASS", "", f"alloy={actual['alloy']} upgrades={ups} settled={settled}h"))

    with REPORT.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["zone", "scenario", "result", "code", "detail"])
        w.writerows(rows)

    for row in rows:
        print(f"[{row[2]:4}] {row[0]:3} {row[1]:14} {row[3]:34} {row[4]}")
    print(f"=== 数值回归：{len(rows)} 项，失败 {failures}；报告 {REPORT.name} ===")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
