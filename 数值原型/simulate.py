#!/usr/bin/env python3
import argparse
import csv
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parent
ZONE_FILE = ROOT / "zone_config.csv"
COST_FILE = ROOT / "module_upgrade_cost.csv"
SIM_FILE = ROOT / "simulation_results.csv"
POWER_FILE = ROOT / "upgrade_power_simulation.csv"
REPORT_FILE = ROOT / "数值原型报告.md"
RESOURCES = ("alloy", "energy", "data")
ONLINE_MULT = 1.15
COST_BASE = {"alloy": 8000, "energy": 3200, "data": 800}
COST_GROWTH = 1.25
MODULE_SHARE = 0.20
INITIAL_CP_COVERAGE = 0.90

ZONE_FIELDS = [
    "zone_id", "zone_name", "scope", "base_alloy_per_min",
    "base_energy_per_min", "base_data_per_min", "enemy_strength",
    "recommended_cp", "unlock_condition", "offline_efficiency",
    "offline_cap_hours", "entry_module_level",
]
COST_FIELDS = [
    "from_level", "to_level", "alloy_cost", "energy_cost", "data_cost",
    "cumulative_alloy", "cumulative_energy", "cumulative_data",
    "cp_multiplier", "power_multiplier",
]


def default_zones():
    rows = [
        ("Z1", "近地轨道带", "MVP", 50, 20, 5, 90, 100, "START", 0.65, 12, 1),
        ("Z2", "小行星带", "MVP", 150, 60, 15, 547, 608, "Z1_BOSS;DATA:50;ENERGY:90", 0.65, 12, 5),
        ("Z3", "深空外缘", "MVP", 400, 160, 40, 3325, 3694, "Z2_BOSS;DATA:160;ENERGY:162", 0.65, 12, 9),
        ("Z4", "幽暗星渊", "EXTENSION", 900, 360, 90, 20214, 22460, "Z3_BOSS;DATA:500;ENERGY:292", 0.68, 12, 13),
        ("Z5", "湮灭边界", "EXTENSION", 2250, 900, 225, 122901, 136557, "Z4_BOSS;DATA:1500;ENERGY:525", 0.70, 12, 17),
    ]
    return [dict(zip(ZONE_FIELDS, row)) for row in rows]


def default_costs():
    rows = []
    cumulative = {r: 0 for r in RESOURCES}
    for level in range(1, 21):
        costs = {
            r: 0 if level == 1 else math.ceil(COST_BASE[r] * COST_GROWTH ** (level - 1))
            for r in RESOURCES
        }
        for r in RESOURCES:
            cumulative[r] += costs[r]
        rows.append({
            "from_level": level - 1,
            "to_level": level,
            "alloy_cost": costs["alloy"],
            "energy_cost": costs["energy"],
            "data_cost": costs["data"],
            "cumulative_alloy": cumulative["alloy"],
            "cumulative_energy": cumulative["energy"],
            "cumulative_data": cumulative["data"],
            "cp_multiplier": round(1 + 0.25 * (level - 1), 2),
            "power_multiplier": round(1 + 0.1 * (level - 1), 2),
        })
    return rows


def write_csv(path, fields, rows):
    with path.open("w", encoding="utf-8-sig", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)


def read_zones():
    with ZONE_FILE.open(encoding="utf-8-sig", newline="") as f:
        rows = list(csv.DictReader(f))
    for row in rows:
        for key in ("base_alloy_per_min", "base_energy_per_min", "base_data_per_min", "enemy_strength", "recommended_cp"):
            row[key] = int(row[key])
        for key in ("offline_efficiency", "offline_cap_hours", "entry_module_level"):
            row[key] = float(row[key]) if key == "offline_efficiency" else int(row[key])
    return rows


def read_costs():
    with COST_FILE.open(encoding="utf-8-sig", newline="") as f:
        rows = list(csv.DictReader(f))
    for row in rows:
        for key in ("from_level", "to_level", "alloy_cost", "energy_cost", "data_cost", "cumulative_alloy", "cumulative_energy", "cumulative_data"):
            row[key] = int(row[key])
        for key in ("cp_multiplier", "power_multiplier"):
            row[key] = float(row[key])
    return rows


def validate_config(zones, costs):
    if not 3 <= len(zones) <= 5:
        raise ValueError("星区数量必须为 3–5")
    if [row["to_level"] for row in costs] != list(range(1, 21)):
        raise ValueError("改装成本表必须完整覆盖 Lv1–20")
    for zone in zones:
        if not 0.5 <= zone["offline_efficiency"] <= 0.8:
            raise ValueError(f"{zone['zone_id']} 离线效率必须在 50%–80%")
        if not 8 <= zone["offline_cap_hours"] <= 12:
            raise ValueError(f"{zone['zone_id']} 离线上限必须在 8–12 小时")
        if zone["entry_module_level"] >= 19:
            raise ValueError(f"{zone['zone_id']} 至少需要保留两次升级空间")


def next_cost(costs, level):
    return next(row for row in costs if row["to_level"] == level)


def affordable_upgrades(zone, resources, costs):
    spent = {r: 0 for r in RESOURCES}
    count = 0
    for level in range(zone["entry_module_level"] + 1, 21):
        cost = next_cost(costs, level)
        if all(spent[r] + cost[f"{r}_cost"] <= resources[r] for r in RESOURCES):
            for r in RESOURCES:
                spent[r] += cost[f"{r}_cost"]
            count += 1
        else:
            break
    return count, spent


def simulate(zones, costs):
    rows = []
    scenarios = (
        ("online_8h", 8, 8, ONLINE_MULT, 2),
        ("offline_8h", 8, 8, None, 1),
        ("offline_24h_capped", 24, None, None, 2),
    )
    for zone in zones:
        for scenario, actual_hours, fixed_settled, multiplier, target in scenarios:
            settled = fixed_settled if fixed_settled is not None else min(actual_hours, zone["offline_cap_hours"])
            rate_mult = multiplier if multiplier is not None else zone["offline_efficiency"]
            resources = {
                r: math.floor(zone[f"base_{r}_per_min"] * 60 * settled * rate_mult + 1e-9)
                for r in RESOURCES
            }
            count, spent = affordable_upgrades(zone, resources, costs)
            first = next_cost(costs, zone["entry_module_level"] + 1)
            second = next_cost(costs, zone["entry_module_level"] + 2)
            row = {
                "zone_id": zone["zone_id"],
                "scenario": scenario,
                "actual_hours": actual_hours,
                "settled_hours": settled,
                "rate_multiplier": rate_mult,
                "alloy": resources["alloy"],
                "energy": resources["energy"],
                "data": resources["data"],
                "entry_module_level": zone["entry_module_level"],
                "upgrades_affordable": count,
                "target_min_upgrades": target,
                "pace_pass": count >= target,
                "spent_alloy": spent["alloy"],
                "spent_energy": spent["energy"],
                "spent_data": spent["data"],
                "first_upgrade_alloy": first["alloy_cost"],
                "first_upgrade_energy": first["energy_cost"],
                "first_upgrade_data": first["data_cost"],
                "second_upgrade_alloy": second["alloy_cost"],
                "second_upgrade_energy": second["energy_cost"],
                "second_upgrade_data": second["data_cost"],
            }
            rows.append(row)
    return rows


def power_simulation(zones, costs):
    rows = []
    for zone in zones:
        entry = zone["entry_module_level"]
        before = zone["recommended_cp"] * INITIAL_CP_COVERAGE
        entry_mult = next_cost(costs, entry)["cp_multiplier"]
        values = {}
        cumulative_cost = {r: 0 for r in RESOURCES}
        for upgrades in (1, 2):
            cost = next_cost(costs, entry + upgrades)
            for r in RESOURCES:
                cumulative_cost[r] += cost[f"{r}_cost"]
            new_mult = next_cost(costs, entry + upgrades)["cp_multiplier"]
            cp = before * (1 + MODULE_SHARE * (new_mult / entry_mult - 1))
            values[upgrades] = {"cp": cp, "cost": dict(cumulative_cost)}
        cp1, cp2 = values[1]["cp"], values[2]["cp"]
        gain2 = (cp2 / before - 1) * 100
        rows.append({
            "zone_id": zone["zone_id"],
            "entry_module_level": entry,
            "recommended_cp": zone["recommended_cp"],
            "cp_before": round(before, 2),
            "cp_after_1": round(cp1, 2),
            "cp_gain_1_pct": round((cp1 / before - 1) * 100, 3),
            "cp_after_2": round(cp2, 2),
            "cp_gain_2_pct": round(gain2, 3),
            "cp_coverage_before_pct": INITIAL_CP_COVERAGE * 100,
            "cp_coverage_after_2_pct": round(cp2 / zone["recommended_cp"] * 100, 3),
            "two_upgrade_meaningful": gain2 >= 2 - 1e-9,
            "one_upgrade_alloy": values[1]["cost"]["alloy"],
            "one_upgrade_energy": values[1]["cost"]["energy"],
            "one_upgrade_data": values[1]["cost"]["data"],
            "two_upgrade_alloy": values[2]["cost"]["alloy"],
            "two_upgrade_energy": values[2]["cost"]["energy"],
            "two_upgrade_data": values[2]["cost"]["data"],
        })
    return rows


def md_table(headers, rows):
    lines = ["| " + " | ".join(headers) + " |", "|" + "|".join(["---"] * len(headers)) + "|"]
    lines.extend("| " + " | ".join(str(v) for v in row) + " |" for row in rows)
    return "\n".join(lines)


def integer(value):
    return f"{value:,.0f}"


def build_report(zones, costs, simulations, powers):
    lookup = {(r["zone_id"], r["scenario"]): r for r in simulations}
    power_lookup = {r["zone_id"]: r for r in powers}
    all_pace = all(r["pace_pass"] for r in simulations)
    all_power = all(r["two_upgrade_meaningful"] for r in powers)

    zone_rows = []
    slope_rows = []
    for i, zone in enumerate(zones):
        zone_rows.append([
            zone["zone_id"], zone["zone_name"], zone["scope"],
            zone["base_alloy_per_min"], zone["base_energy_per_min"], zone["base_data_per_min"],
            integer(zone["enemy_strength"]), integer(zone["recommended_cp"]), zone["unlock_condition"],
            f"{zone['offline_efficiency']:.0%}", f"{zone['offline_cap_hours']}h", f"Lv{zone['entry_module_level']}",
        ])
        first_cost = next_cost(costs, zone["entry_module_level"] + 1)["alloy_cost"]
        if i == 0:
            slope_rows.append([zone["zone_id"], "—", "—", "—", "—"])
        else:
            prev = zones[i - 1]
            prev_cost = next_cost(costs, prev["entry_module_level"] + 1)["alloy_cost"]
            slope_rows.append([
                zone["zone_id"],
                f"{zone['base_alloy_per_min'] / prev['base_alloy_per_min']:.3f}x",
                f"{first_cost / prev_cost:.3f}x",
                f"{zone['recommended_cp'] / prev['recommended_cp']:.3f}x",
                f"{zone['base_alloy_per_min'] / 50:g}x",
            ])

    cost_rows = [[
        r["to_level"], integer(r["alloy_cost"]), integer(r["energy_cost"]), integer(r["data_cost"]),
        integer(r["cumulative_alloy"]), f"{r['cp_multiplier']:.2f}", f"{r['power_multiplier']:.2f}",
    ] for r in costs]

    sim_rows = []
    for zone in zones:
        zid = zone["zone_id"]
        online = lookup[zid, "online_8h"]
        offline = lookup[zid, "offline_8h"]
        capped = lookup[zid, "offline_24h_capped"]
        sim_rows.append([
            zid, f"Lv{zone['entry_module_level']}",
            f"{integer(online['alloy'])}/{integer(online['energy'])}/{integer(online['data'])}",
            online["upgrades_affordable"],
            f"{integer(offline['alloy'])}/{integer(offline['energy'])}/{integer(offline['data'])}",
            offline["upgrades_affordable"], capped["settled_hours"], capped["upgrades_affordable"],
            "通过" if online["pace_pass"] and offline["pace_pass"] and capped["pace_pass"] else "失败",
        ])

    power_rows = [[
        r["zone_id"], f"Lv{r['entry_module_level']}", integer(r["cp_before"]),
        integer(r["cp_after_1"]), f"{r['cp_gain_1_pct']:.2f}%",
        integer(r["cp_after_2"]), f"{r['cp_gain_2_pct']:.2f}%",
        f"{r['cp_coverage_after_2_pct']:.2f}%",
        "通过" if r["two_upgrade_meaningful"] else "失败",
    ] for r in powers]

    z1_offline_60 = math.floor(50 * 60 * 12 * 0.60)
    z1_two_data = next_cost(costs, 2)["data_cost"] + next_cost(costs, 3)["data_cost"]

    report = f"""# 星渊远征 · 可运行数值原型报告

> 本报告由 `simulate.py` 根据 CSV 自动生成。Z1–Z3 对应当前 MVP，Z4–Z5 仅用于验证后续扩展斜率。

## 1. 运行方式

```bash
python3 simulate.py
```

- 默认读取同目录 `zone_config.csv` 与 `module_upgrade_cost.csv`，重新生成两张模拟结果 CSV 和本报告。
- `python3 simulate.py --init` 会重置为默认配置并运行，修改 CSV 后不要使用该参数。
- 仅使用 Python 标准库，无需安装依赖。

## 2. 模型假设

- 在线产出系数为 `{ONLINE_MULT}`；离线不享受该系数，直接乘星区离线效率。
- 在线 8 小时目标：至少负担 2 次入口等级改装；离线 8 小时目标：至少 1 次；离线 24 小时按 12 小时封顶后目标：至少 2 次。
- 成本为从当前等级升到目标等级的单次成本；Lv1 为初始等级，成本为 0。
- 战力模拟采用等效五模块模型：改装对象占全船战力 20%，初始全船战力为推荐战力的 90%，其他模块不变。
- 两次改装“有意义”的底线为全船战力提升至少 2%；该模型只验证成长反馈，不替代正式战斗公式。
- 收益为毛收益，未扣除跃迁、超频和槽位解锁支出；这些支出口径在调参建议中单独检查。

## 3. CSV 字段模板

### 3.1 `zone_config.csv`

{md_table(["字段", "中文含义", "说明"], [
    ["zone_id", "星区ID", "Z1–Z5，唯一键"],
    ["base_alloy_per_min / base_energy_per_min / base_data_per_min", "基础产出速率", "三资源每分钟基础值"],
    ["enemy_strength", "敌人强度", "敌人等效战力，用于原型对照"],
    ["recommended_cp", "推荐战力", "进入该星区的参考全船战力"],
    ["unlock_condition", "解锁条件", "前置Boss;DATA:n;ENERGY:n"],
    ["offline_efficiency", "离线效率系数", "限定 0.50–0.80"],
    ["offline_cap_hours", "离线上限", "限定 8–12 小时"],
    ["entry_module_level", "入口模块等级", "经济模拟的代表性改装起点"],
])}

### 3.2 `module_upgrade_cost.csv`

{md_table(["字段", "中文含义"], [
    ["from_level / to_level", "改装起始/目标等级"],
    ["alloy_cost / energy_cost / data_cost", "本次升级三资源消耗"],
    ["cumulative_alloy / cumulative_energy / cumulative_data", "从 Lv1 累计到该级的总消耗"],
    ["cp_multiplier", "模块主属性倍率：1 + 0.25 × (Lv - 1)"],
    ["power_multiplier", "模块功耗倍率：1 + 0.10 × (Lv - 1)"],
])}

## 4. 星区数值表

{md_table(["ID", "名称", "范围", "合金/分", "能源/分", "数据/分", "敌人强度", "推荐战力", "解锁条件", "离线效率", "上限", "入口等级"], zone_rows)}

## 5. 产出与成本斜率

{md_table(["星区", "产出环比", "入口单次成本环比", "推荐战力环比", "相对Z1产出"], slope_rows)}

- 星区产出倍率为 `1 / 3 / 8 / 18 / 45`，相邻斜率为 `3.00 / 2.67 / 2.25 / 2.50`。
- 入口等级每次提高 4 级，成本曲线底数为 1.25，因此单次成本理论环比为 `1.25^4 = 2.441`。
- 产出斜率保持在成本斜率附近，避免高星区“更富却更点不起升级”。

## 6. 改装成本曲线（Lv1–20）

{md_table(["目标等级", "合金", "能源", "数据", "累计合金", "战力倍率", "功耗倍率"], cost_rows)}

## 7. 8 小时收益与升级次数模拟

> 三资源格式均为“合金/能源/数据”；升级次数取三种资源共同负担得起的连续次数。

{md_table(["星区", "入口", "在线8h收益", "在线升级", "离线8h收益", "离线升级", "24h实际结算", "24h可升级", "结论"], sim_rows)}

## 8. 1–2 次改装后的战力变化

{md_table(["星区", "入口", "改装前CP", "1次后CP", "1次增幅", "2次后CP", "2次增幅", "2次后门槛覆盖", "意义校验"], power_rows)}

## 9. 模拟结论

- 离线效率范围：`65%–70%`；考虑在线系数后，离线/在线实际收益比为 `56.52%–60.87%`，符合 50%–80% 要求。
- 离线上限：全部为 12 小时；24 小时离线只结算 12 小时，符合 8–12 小时要求。
- 在线 8 小时：各星区均可完成 **2 次**入口等级改装。
- 离线 8 小时：各星区均可完成 **1 次**入口等级改装。
- 离线 24 小时（封顶 12 小时）：各星区均可完成 **2 次**改装，不存在“挂一天只够点一次”。
- 两次改装的全船战力增幅为 **2.00%–10.00%**，达到原型设定的有意义成长底线。
- 综合校验：**{'全部通过' if all_pace and all_power else '存在失败项，请查看 CSV'}**。

## 10. 调参建议

1. **保留 Z1 离线效率 65%，或同步降低前期成本。** 若 Z1 改为 60%，12 小时离线合金仅 {integer(z1_offline_60)}，低于前两次升级所需的 22,500；数据也只有 2,160，低于前两次升级数据成本 {integer(z1_two_data)}。坚持 60% 时，合金成本基数需从 8,000 降至不超过 7,680，能源/数据同比缩减。
2. **新星区产出环比建议守住 2.25–3.00。** 当前入口成本环比约 2.441；低于 2.25 会开始压缩升级次数，高于 3.00 则容易从“每次上线做选择”变成“一次点空多个等级”。
3. **推荐战力增速不必跟随产出增速。** 当前推荐战力约每区 ×6.08，依靠品质、槽位和反应堆补差距；1–2 次普通升级只提供稳步成长，不应直接包办跨星区。
4. **高等级需要额外成长来源。** Z5 两次升级仅提升全船 CP 2%，适合作为日常反馈，不足以支撑大推进。应让高品质替换、第二槽位和反应堆承担跃迁，而不是简单抬高 Lv17–20 的线性收益。
5. **正式模拟应加入其他资源下水口。** 当前三资源成本与产出同比例，因而同时成为限制项；实际还需预留跃迁能源、槽位数据和超频支出。Z1 若同时预留 Z2 解锁的 50 数据，12 小时离线 65% 效率在两次升级后仅剩 40 数据，不建议再提高 Z1 数据成本。
6. **Z4/Z5 是扩展验证区，不并入 6 周 MVP。** 前三区斜率验证通过后，可复用同一脚本扩展内容，无需增加新系统。
7. **采纳后同步设计文档。** 本原型按本次要求为模块升级加入能源成本，并将等级扩展至 Lv20；若正式采纳，需同步《核心数值模型文档》和《飞船改装与装备系统设计》。当前 MVP 可先截取 Lv1–10，避免扩大开发范围。

## 11. 输出文件

- `zone_config.csv`：可编辑星区参数。
- `module_upgrade_cost.csv`：可编辑 Lv1–20 成本与倍率。
- `simulation_results.csv`：15 条分场景模拟明细。
- `upgrade_power_simulation.csv`：5 条战力变化明细。
- `simulate.py`：配置校验、模拟、报告生成一体化脚本。
"""
    REPORT_FILE.write_text(report, encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description="星渊远征数值原型")
    parser.add_argument("--init", action="store_true", help="重置为默认 CSV 配置")
    args = parser.parse_args()
    if args.init or not ZONE_FILE.exists() or not COST_FILE.exists():
        write_csv(ZONE_FILE, ZONE_FIELDS, default_zones())
        write_csv(COST_FILE, COST_FIELDS, default_costs())

    zones = read_zones()
    costs = read_costs()
    validate_config(zones, costs)
    simulations = simulate(zones, costs)
    powers = power_simulation(zones, costs)
    write_csv(SIM_FILE, list(simulations[0]), simulations)
    write_csv(POWER_FILE, list(powers[0]), powers)
    build_report(zones, costs, simulations, powers)

    for row in simulations:
        status = "OK" if row["pace_pass"] else "FAIL"
        print(f"[{status}] {row['zone_id']} {row['scenario']}: upgrades={row['upgrades_affordable']}")
    for row in powers:
        status = "OK" if row["two_upgrade_meaningful"] else "FAIL"
        print(f"[{status}] {row['zone_id']} two-upgrade CP gain={row['cp_gain_2_pct']:.2f}%")
    if not all(r["pace_pass"] for r in simulations) or not all(r["two_upgrade_meaningful"] for r in powers):
        raise SystemExit("数值校验失败，请查看模拟 CSV")
    print("全部数值校验通过。")


if __name__ == "__main__":
    main()
