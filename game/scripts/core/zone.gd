extends RefCounted
## 星区推进：扫描 → 挂机通关 → 手动 Boss → 支付成本解锁下一区。

var cfg
var prod

func _init(config, production) -> void:
	cfg = config
	prod = production


func zone_state(state: Dictionary, zone_id: String) -> Dictionary:
	var zones: Dictionary = state["zone_progress"]["zones"]
	if not zones.has(zone_id):
		zones[zone_id] = {
			"zone_id": zone_id, "unlocked": zone_id == "Z1",
			"cleared": [], "scanned": ["%sN1" % zone_id] if zone_id == "Z1" else [],
			"boss_cleared": false, "first_clear_claimed": false
		}
	return zones[zone_id]


func current_zone(state: Dictionary) -> String:
	return str(state["zone_progress"].get("current_zone", "Z1"))


func current_node(state: Dictionary) -> String:
	return str(state["zone_progress"].get("current_node", "Z1N1"))


func is_unlocked(state: Dictionary, zone_id: String) -> bool:
	return bool(zone_state(state, zone_id).get("unlocked", false))


func is_scanned(state: Dictionary, zone_id: String, node_id: String) -> bool:
	return zone_state(state, zone_id).get("scanned", []).has(node_id)


func is_cleared(state: Dictionary, zone_id: String, node_id: String) -> bool:
	var z := zone_state(state, zone_id)
	if z.get("cleared", []).has(node_id):
		return true
	var node: Dictionary = cfg.node_of(zone_id, node_id)
	if bool(node.get("is_boss", false)) and bool(z.get("boss_cleared", false)):
		return true
	return false


func scan(state: Dictionary, node_id: String) -> Dictionary:
	var zid := current_zone(state)
	var z := zone_state(state, zid)
	var node: Dictionary = cfg.node_of(zid, node_id)
	if node.is_empty():
		return {"ok": false, "reason": "NODE_NOT_IN_ZONE"}
	if z.get("scanned", []).has(node_id):
		return {"ok": false, "reason": "ALREADY_SCANNED"}
	var requires := str(node.get("scan_requires", ""))
	if requires != "" and not is_cleared(state, zid, requires):
		return {"ok": false, "reason": "PREV_NOT_CLEARED"}
	var cost := int(node.get("scan_energy_cost", 0))
	if int(state["resources"]["energy"]) < cost:
		return {"ok": false, "reason": "INSUFFICIENT_ENERGY", "need": cost}
	state["resources"]["energy"] = int(state["resources"]["energy"]) - cost
	z["scanned"].append(node_id)
	return {"ok": true, "cost_energy": cost, "node_id": node_id}


func select_node(state: Dictionary, node_id: String) -> Dictionary:
	var zid := current_zone(state)
	if not is_scanned(state, zid, node_id):
		return {"ok": false, "reason": "NODE_LOCKED"}
	state["zone_progress"]["current_node"] = node_id
	return {"ok": true, "node_id": node_id}


## 挂机通关结算：战力达到敌人强度即可清剿（在线自动战斗）。
func try_clear_node(state: Dictionary) -> Dictionary:
	var zid := current_zone(state)
	var nid := current_node(state)
	var node: Dictionary = cfg.node_of(zid, nid)
	if node.is_empty() or bool(node.get("is_boss", false)):
		return {"cleared": false}
	if is_cleared(state, zid, nid):
		return {"cleared": false}
	if not prod.can_clear_node(state, zid, nid):
		return {"cleared": false, "reason": "CP_TOO_LOW"}
	zone_state(state, zid)["cleared"].append(nid)
	return {"cleared": true, "node_id": nid}


func challenge_boss(state: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var zid := current_zone(state)
	var node_id := ""
	for n in cfg.zone_of(zid).get("nodes", []):
		if bool(n.get("is_boss", false)):
			node_id = str(n["node_id"])
	if node_id == "" or not is_scanned(state, zid, node_id):
		return {"ok": false, "reason": "BOSS_NOT_SCANNED"}
	var node: Dictionary = cfg.node_of(zid, node_id)
	var boss: Dictionary = cfg.boss_of(str(node.get("boss_id", "")))
	var preview: Dictionary = prod.boss_preview(state, str(node.get("boss_id", "")))
	var chance: float = float(preview["chance"])
	var win := rng.randf() < chance
	var result := {
		"ok": true, "win": win, "chance": chance, "boss": boss.get("name", "Boss"),
		"cp_effective": int(preview["cp_int"]), "notes": preview["notes"]
	}
	if not win:
		return result

	var z := zone_state(state, zid)
	var first := not bool(z.get("boss_cleared", false))
	z["boss_cleared"] = true
	if first and not bool(z.get("first_clear_claimed", false)):
		z["first_clear_claimed"] = true
		var zone: Dictionary = cfg.zone_of(zid)
		var alloy := int(zone.get("base_alloy_per_min", 0)) * 120
		var data := int(zone.get("base_data_per_min", 0)) * 60
		state["resources"]["alloy"] = int(state["resources"]["alloy"]) + alloy
		state["resources"]["data"] = int(state["resources"]["data"]) + data
		result["first_clear"] = true
		result["reward"] = {"alloy": alloy, "data": data}
		var drop: Dictionary = boss.get("drop", {})
		if not drop.is_empty():
			result["drop"] = drop
	return result


func unlock_zone(state: Dictionary, zone_id: String) -> Dictionary:
	var zone: Dictionary = cfg.zone_of(zone_id)
	if zone.is_empty():
		return {"ok": false, "reason": "ZONE_NOT_FOUND"}
	if is_unlocked(state, zone_id):
		return {"ok": false, "reason": "ALREADY_UNLOCKED"}
	var need_boss_zone := str(zone.get("unlock_boss_zone", ""))
	if need_boss_zone != "":
		if not bool(zone_state(state, need_boss_zone).get("boss_cleared", false)):
			return {"ok": false, "reason": "PREREQUISITE_NOT_MET"}
	var costs: Dictionary = zone.get("unlock_costs", {})
	var need_data := int(costs.get("data", 0))
	var need_energy := maxi(int(costs.get("energy", 0)), int(zone.get("jump_energy_cost", 0)))
	if int(state["resources"]["data"]) < need_data or int(state["resources"]["energy"]) < need_energy:
		return {"ok": false, "reason": "INSUFFICIENT_RESOURCES", "need_data": need_data, "need_energy": need_energy}
	state["resources"]["data"] = int(state["resources"]["data"]) - need_data
	state["resources"]["energy"] = int(state["resources"]["energy"]) - need_energy
	var z := zone_state(state, zone_id)
	z["unlocked"] = true
	if z.get("scanned", []).is_empty():
		z["scanned"] = ["%sN1" % zone_id]
	state["zone_progress"]["current_zone"] = zone_id
	state["zone_progress"]["current_node"] = "%sN1" % zone_id
	return {"ok": true, "zone_id": zone_id}


func next_zone_id(state: Dictionary) -> String:
	var cur := current_zone(state)
	var order := ["Z1", "Z2", "Z3", "Z4", "Z5"]
	var i := order.find(cur)
	if i < 0 or i + 1 >= order.size():
		return ""
	return order[i + 1]
