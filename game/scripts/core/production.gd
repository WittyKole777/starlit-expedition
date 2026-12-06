extends RefCounted
## 产出与战斗：在线/离线共用同一套速率公式。
## rate = base × node_mult × gather × context × battle

var cfg
var ship

func _init(config, shipmath) -> void:
	cfg = config
	ship = shipmath


func context_multiplier(zone_id: String, context: String) -> float:
	if context == "ONLINE":
		return float(cfg.online_mult_bp) / 10000.0
	return float(cfg.zone_of(zone_id).get("offline_efficiency_bp", 6500)) / 10000.0


func battle_multiplier(state: Dictionary, zone_id: String, node_id: String) -> float:
	var node: Dictionary = cfg.node_of(zone_id, node_id)
	if node.is_empty():
		return 0.0
	var cp := float(ship.derived(state)["cp"])
	if cp >= float(node.get("enemy_strength", 0)):
		return 1.0
	return 0.5


func rates_per_min(state: Dictionary, zone_id: String, node_id: String, context: String) -> Dictionary:
	var zone: Dictionary = cfg.zone_of(zone_id)
	var node: Dictionary = cfg.node_of(zone_id, node_id)
	if zone.is_empty() or node.is_empty():
		return {"alloy": 0.0, "energy": 0.0, "data": 0.0}
	var gather: Dictionary = ship.gather_factors(state, context)
	var ctx := context_multiplier(zone_id, context)
	var bm := battle_multiplier(state, zone_id, node_id)
	var nm := float(node.get("output_multiplier_bp", 10000)) / 10000.0
	var out := {}
	for res in ["alloy", "energy", "data"]:
		out[res] = float(zone.get("base_%s_per_min" % res, 0)) * nm * float(gather[res]) * ctx * bm
	return out


## Boss 胜率：用“抗性 + 条件词条”修正后的有效战力计算。
func boss_preview(state: Dictionary, boss_id: String) -> Dictionary:
	var boss: Dictionary = cfg.boss_of(boss_id)
	var enemy := float(boss.get("base_cp", 1))
	var combat: Dictionary = ship.combat_cp(state, boss.get("tags", []), boss.get("resistances", {}))
	var ratio: float = float(combat["cp_effective"]) / maxf(enemy, 1.0)
	var chance: float = clampf((ratio - 0.70) / 0.50, 0.02, 0.98)
	return {
		"boss_id": boss_id,
		"tags": boss.get("tags", []),
		"cp_base": float(combat["cp_base"]),
		"cp_effective": float(combat["cp_effective"]),
		"cp_int": int(combat["cp_int"]),
		"notes": combat["notes"],
		"chance": chance
	}


func boss_win_chance(state: Dictionary, boss_id: String) -> float:
	return float(boss_preview(state, boss_id)["chance"])


## 节点清剿条件：战力达到敌人强度即可稳定推进。
func can_clear_node(state: Dictionary, zone_id: String, node_id: String) -> bool:
	var node: Dictionary = cfg.node_of(zone_id, node_id)
	if node.is_empty():
		return false
	return float(ship.derived(state)["cp"]) >= float(node.get("enemy_strength", 0))
