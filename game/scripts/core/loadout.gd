extends RefCounted
## 改装：槽位/类型/唯一占用/电力四重校验。提交前预览与提交使用同一套计算。

var cfg
var ship

const REACTOR_COSTS := {
	1: {"alloy": 5000, "data": 150},
	2: {"alloy": 12000, "data": 300},
	3: {"alloy": 25000, "data": 600},
	4: {"alloy": 50000, "data": 1200},
	5: {"alloy": 90000, "data": 2400}
}

func _init(config, shipmath) -> void:
	cfg = config
	ship = shipmath


func find_slot(state: Dictionary, slot_id: String) -> Dictionary:
	for s in state.get("slots", []):
		if str(s.get("slot_id", "")) == slot_id:
			return s
	return {}


func find_instance(state: Dictionary, iid: String) -> Dictionary:
	for it in state.get("inventory", []):
		if str(it.get("instance_id", "")) == iid:
			return it
	return {}


func owner_slot_id(state: Dictionary, iid: String) -> String:
	for s in state.get("slots", []):
		if str(s.get("module_instance_id", "")) == iid:
			return str(s.get("slot_id", ""))
	return ""


func _derived_with(state: Dictionary, slot_id: String, iid: String) -> Dictionary:
	var copy: Dictionary = state.duplicate(true)
	for s in copy["slots"]:
		if str(s["slot_id"]) == slot_id:
			s["module_instance_id"] = iid
	return ship.derived(copy)


func _recalc_index(state: Dictionary) -> void:
	var idx := {}
	for it in state.get("inventory", []):
		idx[str(it["instance_id"])] = it
	state["inventory_index"] = idx


func preview(state: Dictionary, iid: String, slot_id: String) -> Dictionary:
	_recalc_index(state)
	var reasons: Array = []
	var inst := find_instance(state, iid)
	var slot := find_slot(state, slot_id)
	if inst.is_empty():
		reasons.append("MODULE_NOT_FOUND")
	if slot.is_empty():
		reasons.append("SLOT_NOT_FOUND")
	elif not bool(slot.get("unlocked", false)):
		reasons.append("SLOT_LOCKED")
	if not inst.is_empty() and not slot.is_empty():
		var m: Dictionary = cfg.module_of(str(inst["module_id"]))
		var accepts: Array = cfg.SLOT_ACCEPTS.get(str(slot["slot_type"]), [])
		if not accepts.has(str(m.get("module_type", ""))):
			reasons.append("SLOT_TYPE_MISMATCH")
	var owner := owner_slot_id(state, iid)
	if owner != "" and owner != slot_id:
		reasons.append("MODULE_ALREADY_EQUIPPED")

	var before: Dictionary = ship.derived(state)
	var after: Dictionary = _derived_with(state, slot_id, iid) if inst.size() > 0 and slot.size() > 0 else before
	var over := maxi(0, int(after["total_power"]) - int(after["reactor_output"]))
	if over > 0:
		reasons.append("OVER_POWER")
	return {
		"ok": reasons.is_empty(),
		"reasons": reasons,
		"target_slot_id": slot_id,
		"before": before,
		"after": after,
		"power_before": int(before["total_power"]),
		"power_after": int(after["total_power"]),
		"power_over_by": over,
		"cp_before": float(before["cp"]),
		"cp_after": float(after["cp"])
	}


func equip(state: Dictionary, iid: String, slot_id: String) -> Dictionary:
	var p := preview(state, iid, slot_id)
	if not bool(p["ok"]):
		return {"ok": false, "reasons": p["reasons"]}
	for s in state["slots"]:
		if str(s["slot_id"]) == slot_id:
			s["module_instance_id"] = iid
	return {"ok": true, "power": p["power_after"], "cp": p["cp_after"]}


func unequip(state: Dictionary, slot_id: String) -> Dictionary:
	for s in state["slots"]:
		if str(s["slot_id"]) == slot_id:
			s["module_instance_id"] = ""
			return {"ok": true}
	return {"ok": false, "reasons": ["SLOT_NOT_FOUND"]}


func upgrade(state: Dictionary, iid: String) -> Dictionary:
	var inst := find_instance(state, iid)
	if inst.is_empty():
		return {"ok": false, "reasons": ["MODULE_NOT_FOUND"]}
	var m: Dictionary = cfg.module_of(str(inst["module_id"]))
	var lv := int(inst.get("level", 1))
	var max_lv := int(m.get("max_level", 20))
	if lv >= max_lv:
		return {"ok": false, "reasons": ["MAX_LEVEL"]}
	var cost: Dictionary = cfg.cost_of(lv + 1)
	var res: Dictionary = state["resources"]
	if int(res["alloy"]) < int(cost["alloy"]) or int(res["energy"]) < int(cost["energy"]) or int(res["data"]) < int(cost["data"]):
		return {"ok": false, "reasons": ["INSUFFICIENT_RESOURCES"]}

	# 已装备件升级后仍需满足电力约束。
	var old_power: int = ship.final_power(inst)
	inst["level"] = lv + 1
	var new_power: int = ship.final_power(inst)
	var totals: int = final_power_total(state)
	if totals - old_power + new_power > ship.reactor_output(state):
		inst["level"] = lv
		return {"ok": false, "reasons": ["OVER_POWER"]}

	res["alloy"] = int(res["alloy"]) - int(cost["alloy"])
	res["energy"] = int(res["energy"]) - int(cost["energy"])
	res["data"] = int(res["data"]) - int(cost["data"])
	inst["invested_alloy"] = int(inst.get("invested_alloy", 0)) + int(cost["alloy"])
	return {"ok": true, "level": lv + 1, "cost": cost}


func final_power_total(state: Dictionary) -> int:
	var sum := 0
	for it in state.get("inventory", []):
		if owner_slot_id(state, str(it["instance_id"])) != "":
			sum += ship.final_power(it)
	return sum


func reactor_upgrade(state: Dictionary) -> Dictionary:
	var lv := int(state.get("reactor_level", 0))
	if lv >= 5:
		return {"ok": false, "reasons": ["MAX_LEVEL"]}
	var cost: Dictionary = REACTOR_COSTS[lv + 1]
	var res: Dictionary = state["resources"]
	if int(res["alloy"]) < int(cost["alloy"]) or int(res["data"]) < int(cost["data"]):
		return {"ok": false, "reasons": ["INSUFFICIENT_RESOURCES"], "cost": cost}
	res["alloy"] = int(res["alloy"]) - int(cost["alloy"])
	res["data"] = int(res["data"]) - int(cost["data"])
	state["reactor_level"] = lv + 1
	return {"ok": true, "level": lv + 1, "cost": cost}


func unlock_slot(state: Dictionary, slot_id: String) -> Dictionary:
	var slot := find_slot(state, slot_id)
	if slot.is_empty():
		return {"ok": false, "reasons": ["SLOT_NOT_FOUND"]}
	if bool(slot.get("unlocked", false)):
		return {"ok": false, "reasons": ["ALREADY_UNLOCKED"]}
	var need_node := str(slot.get("unlock_node", ""))
	if need_node != "" and not _node_cleared_anywhere(state, need_node):
		return {"ok": false, "reasons": ["PREREQUISITE_NOT_MET"], "need_node": need_node}
	var need := int(slot.get("unlock_data", 0))
	if int(state["resources"]["data"]) < need:
		return {"ok": false, "reasons": ["INSUFFICIENT_RESOURCES"], "need_data": need}
	state["resources"]["data"] = int(state["resources"]["data"]) - need
	slot["unlocked"] = true
	return {"ok": true, "cost_data": need}


func _node_cleared_anywhere(state: Dictionary, node_id: String) -> bool:
	var zone_id := node_id.substr(0, 2)
	var z: Dictionary = state["zone_progress"]["zones"].get(zone_id, {})
	if z.is_empty():
		return false
	if z.get("cleared", []).has(node_id):
		return true
	if bool(z.get("boss_cleared", false)) and node_id.ends_with("N4"):
		return true
	return false
