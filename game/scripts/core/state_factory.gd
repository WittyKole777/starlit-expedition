extends RefCounted
## 状态工厂：新档、实例生成、读档归一化。测试可直接调用，不依赖 Autoload。

const CFG := preload("res://scripts/core/config_db.gd")


static func now_ms() -> int:
	return int(Time.get_unix_time_from_system() * 1000.0)


static func new_state(cfg) -> Dictionary:
	var t := now_ms()
	var slots: Array = []
	for d in cfg.SLOT_DEFS:
		slots.append({
			"slot_id": d["slot_id"], "slot_type": d["slot_type"],
			"unlocked": bool(d["unlocked"]), "module_instance_id": "",
			"unlock_data": int(d.get("unlock_data", 0)),
			"unlock_node": str(d.get("unlock_node", ""))
		})
	var state := {
		"schema_version": 1,
		"revision": 0,
		"save_id": "save_local_01",
		"player_id": "player_local_01",
		"created_at_ms": t,
		"last_settled_at_ms": t,
		"last_seen_at_ms": t,
		"resources": {"alloy": 0, "energy": 0, "data": 0, "stardust": 0},
		"reactor_level": 0,
		"slots": slots,
		"inventory": [],
		"zone_progress": {
			"current_zone": "Z1", "current_node": "Z1N1",
			"zones": {
				"Z1": {"zone_id": "Z1", "unlocked": true, "cleared": [], "scanned": ["Z1N1"], "boss_cleared": false, "first_clear_claimed": false}
			}
		},
		"event_state": {"next_seq": 1, "pity": 0, "active_event": null, "resolved": []},
		"pending_settlement": null,
		"last_claimed_settlement_id": "",
		"time_state": {"source": "LOCAL", "trust": "UNVERIFIED"},
		"settings": {"privacy_consent": false, "privacy_consent_decided": false}
	}
	return state


static func install_starter_kit(cfg, state: Dictionary, rng: RandomNumberGenerator) -> void:
	var kit := [
		["MOD_KINETIC_CANNON", "slot_weapon_01"],
		["MOD_STANDARD_SHIELD", "slot_shield_01"],
		["MOD_STANDARD_ENGINE", "slot_engine_01"],
		["MOD_MINING_LASER", "slot_special_01"],
		["MOD_AI_CORE", "slot_core_01"]
	]
	var n := 1
	for row in kit:
		var iid := "mi_%012d" % n
		n += 1
		var inst := make_instance(cfg, str(row[0]), "WHITE", rng, iid)
		state["inventory"].append(inst)
		for s in state["slots"]:
			if str(s["slot_id"]) == str(row[1]):
				s["module_instance_id"] = iid
	rebuild_index(state)


static func make_instance(cfg, module_id: String, quality: String, rng: RandomNumberGenerator, iid: String) -> Dictionary:
	var m: Dictionary = cfg.module_of(module_id)
	var rolled: Array = []
	var fixed_count := int(cfg.QUALITY_FIXED_COUNT.get(quality, 0))
	var rand_count := int(cfg.QUALITY_AFFIX_COUNT.get(quality, 0))

	var fixed_ids: Array = m.get("fixed_affix_ids", [])
	for i in range(mini(fixed_count, fixed_ids.size())):
		rolled.append(_roll_one(cfg, str(fixed_ids[i]), rng, "FIXED"))

	var pool: Array = m.get("affix_pool_ids", []).duplicate()
	pool.shuffle()
	for i in range(mini(rand_count, pool.size())):
		rolled.append(_roll_one(cfg, str(pool[i]), rng, "RANDOM"))

	return {
		"instance_id": iid,
		"module_id": module_id,
		"quality": quality,
		"level": 1,
		"rolled_affixes": rolled,
		"invested_alloy": 0
	}


static func _roll_one(cfg, affix_id: String, rng: RandomNumberGenerator, kind: String) -> Dictionary:
	var a: Dictionary = cfg.affix_of(affix_id)
	if a.is_empty():
		return {"affix_id": affix_id, "kind": kind, "base_roll": 0, "final_value": 0}
	var lo := int(a.get("min_value", 0))
	var hi := int(a.get("max_value", lo))
	var step := maxi(1, int(a.get("roll_step", 1)))
	var steps := maxi(1, int((hi - lo) / step) + 1)
	var base := lo + rng.randi_range(0, steps - 1) * step
	var float_bp := int(a.get("float_bp", 0))
	var final := base
	if float_bp > 0:
		var pct := rng.randf_range(-float(float_bp) / 10000.0, float(float_bp) / 10000.0)
		final = int(round(float(base) * (1.0 + pct)))
	final = clampi(final, lo, maxi(hi, lo))
	return {"affix_id": affix_id, "kind": kind, "base_roll": base, "final_value": final}


static func rebuild_index(state: Dictionary) -> void:
	var idx := {}
	for it in state.get("inventory", []):
		idx[str(it["instance_id"])] = it
	state["inventory_index"] = idx


## 读档归一化：JSON 数字为 float，统一转回 int；补齐缺失槽位与字段。
static func normalize(state: Dictionary, cfg) -> Dictionary:
	state["revision"] = int(state.get("revision", 0))
	state["schema_version"] = int(state.get("schema_version", 1))
	for k in ["created_at_ms", "last_settled_at_ms", "last_seen_at_ms"]:
		state[k] = int(state.get(k, 0))
	var res: Dictionary = state.get("resources", {})
	for r in ["alloy", "energy", "data", "stardust"]:
		res[r] = int(res.get(r, 0))
	state["resources"] = res
	state["reactor_level"] = int(state.get("reactor_level", 0))
	for s in state.get("slots", []):
		s["unlocked"] = bool(s.get("unlocked", false))
		s["unlock_data"] = int(s.get("unlock_data", 0))
	for it in state.get("inventory", []):
		it["level"] = int(it.get("level", 1))
		it["invested_alloy"] = int(it.get("invested_alloy", 0))
		for a in it.get("rolled_affixes", []):
			a["base_roll"] = int(a.get("base_roll", 0))
			a["final_value"] = int(a.get("final_value", 0))
	var zp: Dictionary = state.get("zone_progress", {})
	for z in zp.get("zones", {}).values():
		z["cleared"] = z.get("cleared", [])
		z["scanned"] = z.get("scanned", [])
		z["unlocked"] = bool(z.get("unlocked", false))
		z["boss_cleared"] = bool(z.get("boss_cleared", false))
		z["first_clear_claimed"] = bool(z.get("first_clear_claimed", false))
	state["zone_progress"] = zp
	state["event_state"] = state.get("event_state", {"next_seq": 1, "pity": 0, "active_event": null, "resolved": []})
	state["settings"] = state.get("settings", {"privacy_consent": false})
	state["settings"]["privacy_consent"] = bool(state["settings"].get("privacy_consent", false))
	state["settings"]["privacy_consent_decided"] = bool(state["settings"].get("privacy_consent_decided", false))
	if state.get("pending_settlement", null) != null:
		var p: Dictionary = state["pending_settlement"]
		for k in ["from_ms", "to_ms", "elapsed_ms", "capped_ms", "created_at_ms"]:
			p[k] = int(p.get(k, 0))
		for r in ["alloy", "energy", "data"]:
			p["resource_delta"][r] = int(p["resource_delta"].get(r, 0))
	rebuild_index(state)
	return state
