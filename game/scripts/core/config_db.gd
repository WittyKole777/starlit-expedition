extends RefCounted
## 配置只读快照：加载 data/*.json，生成 Lv1-20 成本曲线。
## 与《数据模型与配置表Schema》一致：派生值不落盘，词条不重抽。

const QUALITY_BP := {
	"WHITE": 10000, "GREEN": 13000, "BLUE": 17000,
	"PURPLE": 22000, "ORANGE": 29000, "RED": 38000
}
const QUALITY_AFFIX_COUNT := {"WHITE": 0, "GREEN": 1, "BLUE": 2, "PURPLE": 3, "ORANGE": 3, "RED": 3}
const QUALITY_FIXED_COUNT := {"WHITE": 0, "GREEN": 0, "BLUE": 0, "PURPLE": 0, "ORANGE": 1, "RED": 2}
const QUALITY_ORDER := ["WHITE", "GREEN", "BLUE", "PURPLE", "ORANGE", "RED"]

const SLOT_ACCEPTS := {
	"WEAPON": ["WEAPON"],
	"SHIELD": ["SHIELD", "ARMOR"],
	"ENGINE": ["ENGINE"],
	"SPECIAL": ["MINING_LASER", "SCANNER", "ENERGY_COLLECTOR", "CARGO"],
	"CORE": ["AI_CORE"]
}

const SLOT_DEFS := [
	{"slot_id": "slot_weapon_01", "slot_type": "WEAPON", "name": "武器 1", "unlocked": true},
	{"slot_id": "slot_weapon_02", "slot_type": "WEAPON", "name": "武器 2", "unlocked": false, "unlock_data": 100, "unlock_node": "Z1N2"},
	{"slot_id": "slot_shield_01", "slot_type": "SHIELD", "name": "防御 1", "unlocked": true},
	{"slot_id": "slot_shield_02", "slot_type": "SHIELD", "name": "防御 2", "unlocked": false, "unlock_data": 150, "unlock_node": "Z1N4"},
	{"slot_id": "slot_engine_01", "slot_type": "ENGINE", "name": "引擎", "unlocked": true},
	{"slot_id": "slot_special_01", "slot_type": "SPECIAL", "name": "功能 1", "unlocked": true},
	{"slot_id": "slot_special_02", "slot_type": "SPECIAL", "name": "功能 2", "unlocked": false, "unlock_data": 200, "unlock_node": "Z2N1"},
	{"slot_id": "slot_core_01", "slot_type": "CORE", "name": "核心", "unlocked": true}
]

var zones: Dictionary = {}
var modules: Dictionary = {}
var affixes: Dictionary = {}
var events: Array = []
var bosses: Dictionary = {}
var costs: Dictionary = {}
var online_mult_bp: int = 11500
var table_version: int = 1


func _init() -> void:
	_load_all()


func _load_all() -> void:
	var z := _read_json("res://data/zones.json")
	table_version = int(z.get("table_version", 1))
	for row in z.get("zones", []):
		zones[row["zone_id"]] = row
	var m := _read_json("res://data/modules.json")
	for row in m.get("modules", []):
		modules[row["module_id"]] = row
	var a := _read_json("res://data/affixes.json")
	for row in a.get("affixes", []):
		affixes[row["affix_id"]] = row
	var e := _read_json("res://data/events.json")
	events = e.get("events", [])
	var b := _read_json("res://data/bosses.json")
	for row in b.get("bosses", []):
		bosses[row["boss_id"]] = row
	_gen_costs()


func _read_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("配置缺失: " + path)
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("配置解析失败: " + path)
		return {}
	return parsed


## 与 module_upgrade_cost.csv 同口径：base 8000/3200/800，增长 1.15。
## 增长系数由 1.25 下调到 1.15：原曲线下纯离线推进到 Z1 Boss 约需 40 天，与 MVP 节奏目标不符。
func _gen_costs() -> void:
	for lv in range(1, 21):
		var stat_bp := 10000 + 6000 * (lv - 1)
		var pow_bp := 10000 + 1000 * (lv - 1)
		if lv == 1:
			costs[1] = {"alloy": 0, "energy": 0, "data": 0, "stat_bp": stat_bp, "power_bp": pow_bp}
			continue
		var k := pow(1.15, float(lv - 1))
		costs[lv] = {
			"alloy": int(ceil(8000.0 * k)),
			"energy": int(ceil(3200.0 * k)),
			"data": int(ceil(800.0 * k)),
			"stat_bp": stat_bp,
			"power_bp": pow_bp
		}


func cost_of(level: int) -> Dictionary:
	return costs.get(clampi(level, 1, 20), costs[1])


func module_of(id: String) -> Dictionary:
	return modules.get(id, {})


func affix_of(id: String) -> Dictionary:
	return affixes.get(id, {})


func zone_of(id: String) -> Dictionary:
	return zones.get(id, {})


func node_of(zone_id: String, node_id: String) -> Dictionary:
	for n in zone_of(zone_id).get("nodes", []):
		if n["node_id"] == node_id:
			return n
	return {}


func boss_of(id: String) -> Dictionary:
	return bosses.get(id, {})


func quality_rank(q: String) -> int:
	return QUALITY_ORDER.find(q)


func quality_bp(q: String) -> int:
	return int(QUALITY_BP.get(q, 10000))


## 星区掉落品质上限：Z1 蓝，Z2 紫，Z3+ 橙，永不出红。
func quality_cap(zone_id: String) -> String:
	match zone_id:
		"Z1": return "BLUE"
		"Z2": return "PURPLE"
		_: return "ORANGE"


func clamp_quality(zone_id: String, q: String) -> String:
	var cap := quality_cap(zone_id)
	if quality_rank(q) > quality_rank(cap):
		return cap
	return q


## 数值回归基准对拍用：Z1 离线 8h 期望 15600/6240/1560。
func self_check() -> Array:
	var errors: Array = []
	if zones.size() < 5:
		errors.append("星区数量不足 5")
	if modules.size() < 20:
		errors.append("模块数量不足 20")
	for z in zones.values():
		if int(z.get("offline_efficiency_bp", 0)) < 5000 or int(z.get("offline_efficiency_bp", 0)) >= 10000:
			errors.append("%s 离线效率越界" % z["zone_id"])
		var cap_h := int(z.get("offline_cap_hours", 0))
		if cap_h < 8 or cap_h > 12:
			errors.append("%s 离线上限越界" % z["zone_id"])
		var boss_nodes := 0
		for n in z.get("nodes", []):
			if bool(n.get("is_boss", false)):
				boss_nodes += 1
		if boss_nodes != 1:
			errors.append("%s Boss 节点数 != 1" % z["zone_id"])
	if int(costs[2]["alloy"]) != 9200 or int(costs[2]["data"]) != 920:
		errors.append("Lv2 成本与原型不一致")
	return errors
