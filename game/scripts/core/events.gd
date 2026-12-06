extends RefCounted
## 在线主动事件：每次上线保底 1 个；离线不触发；选项与奖励同事务。
## 资源奖励按星区产出倍率 S = base_alloy / 50 缩放，模块数量不缩放。

var cfg
var prod
var ship

func _init(config, production, shipmath) -> void:
	cfg = config
	prod = production
	ship = shipmath


func _event_by_id(event_id: String) -> Dictionary:
	for e in cfg.events:
		if str(e["event_id"]) == event_id:
			return e
	return {}


func ensure(state: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var es: Dictionary = state["event_state"]
	if es.get("active_event", null) != null:
		return {"created": false, "event": es["active_event"]}

	var chosen: Dictionary = {}
	if int(es.get("next_seq", 1)) <= 1:
		for e in cfg.events:
			if bool(e.get("is_initial", false)):
				chosen = e
				break
	if chosen.is_empty():
		var total := 0
		for e in cfg.events:
			total += int(e.get("weight", 1))
		var roll := rng.randi_range(1, maxi(total, 1))
		var acc := 0
		for e in cfg.events:
			acc += int(e.get("weight", 1))
			if roll <= acc:
				chosen = e
				break
	if chosen.is_empty():
		return {"created": false, "event": null}

	var seq := int(es.get("next_seq", 1))
	es["next_seq"] = seq + 1
	var inst := {
		"event_instance_id": "evi_%06d" % seq,
		"event_id": str(chosen["event_id"]),
		"created_at_ms": int(Time.get_unix_time_from_system() * 1000.0)
	}
	es["active_event"] = inst
	return {"created": true, "event": inst, "config": chosen}


func active_config(state: Dictionary) -> Dictionary:
	var ae = state["event_state"].get("active_event", null)
	if ae == null:
		return {}
	return _event_by_id(str(ae.get("event_id", "")))


func resolve(state: Dictionary, option_id: String, rng: RandomNumberGenerator) -> Dictionary:
	var es: Dictionary = state["event_state"]
	var ae = es.get("active_event", null)
	if ae == null:
		return {"ok": false, "reason": "NO_ACTIVE_EVENT"}
	var ev := _event_by_id(str(ae.get("event_id", "")))
	if ev.is_empty():
		return {"ok": false, "reason": "EVENT_CONFIG_MISSING"}
	var option: Dictionary = {}
	for o in ev.get("options", []):
		if str(o["option_id"]) == option_id:
			option = o
			break
	if option.is_empty():
		return {"ok": false, "reason": "OPTION_NOT_FOUND"}

	var cost: Dictionary = option.get("cost", {})
	var zone_id := str(state["zone_progress"].get("current_zone", "Z1"))
	var scale := float(cfg.zone_of(zone_id).get("base_alloy_per_min", 50)) / 50.0
	var need_energy := int(ceil(float(cost.get("energy", 0)) * scale))
	if int(state["resources"]["energy"]) < need_energy:
		return {"ok": false, "reason": "INSUFFICIENT_ENERGY", "need": need_energy}
	if need_energy > 0:
		state["resources"]["energy"] = int(state["resources"]["energy"]) - need_energy

	var action := str(option.get("action_type", "BYPASS"))
	var success := true
	var chance := 1.0
	match action:
		"BATTLE":
			var nid := str(state["zone_progress"].get("current_node", "Z1N1"))
			var node: Dictionary = cfg.node_of(zone_id, nid)
			var base_cp := float(node.get("recommended_cp", 100))
			var enemy_cp := base_cp * float(ev.get("enemy_strength_mult_bp", 10000)) / 10000.0
			var cp := float(ship.derived(state)["cp"])
			var ratio: float = cp / maxf(enemy_cp, 1.0)
			chance = clampf((ratio - 0.70) / 0.50, 0.02, 0.98)
			success = rng.randf() < chance
		"LANDER":
			chance = float(option.get("success_rate_bp", 10000)) / 10000.0
			success = rng.randf() < chance
		_:
			success = true

	var payload: Dictionary = option.get("on_success", {}) if success else option.get("on_fail", {})
	var gained := _grant(state, payload, zone_id, scale, rng)
	var key := "%s:%s" % [str(ae["event_instance_id"]), option_id]
	es["resolved"] = es.get("resolved", [])
	es["resolved"].append(key)
	if es["resolved"].size() > 32:
		es["resolved"] = es["resolved"].slice(es["resolved"].size() - 32)
	es["active_event"] = null
	return {
		"ok": true, "success": success, "chance": chance,
		"action": action, "gained": gained, "key": key,
		"text": str(payload.get("text", "")),
		"event_name": str(ev.get("name", ""))
	}


func _grant(state: Dictionary, payload: Dictionary, zone_id: String, scale: float, rng: RandomNumberGenerator) -> Dictionary:
	var gained := {"alloy": 0, "energy": 0, "data": 0, "module": {}}
	for res in ["alloy", "energy", "data"]:
		var amount := int(floor(float(payload.get(res, 0)) * scale + 1e-6))
		if amount > 0:
			state["resources"][res] = int(state["resources"][res]) + amount
			gained[res] = amount
	var tier := str(payload.get("module_tier", ""))
	if tier != "":
		var q := _roll_quality(tier, rng)
		q = cfg.clamp_quality(zone_id, q)
		var mod := _pick_module(q, rng)
		if not mod.is_empty():
			gained["module"] = {"module_id": mod["module_id"], "quality": q}
	return gained


func _roll_quality(tier: String, rng: RandomNumberGenerator) -> String:
	var table: Array = []
	match tier:
		"GREEN_PLUS":
			table = [["GREEN", 70], ["BLUE", 25], ["PURPLE", 5]]
		"BLUE_PLUS":
			table = [["BLUE", 80], ["PURPLE", 15], ["ORANGE", 5]]
		"PURPLE_PLUS":
			table = [["PURPLE", 90], ["ORANGE", 10]]
		_:
			return "GREEN"
	var roll := rng.randi_range(1, 100)
	var acc := 0
	for row in table:
		acc += int(row[1])
		if roll <= acc:
			return str(row[0])
	return str(table[0][0])


func _pick_module(quality: String, rng: RandomNumberGenerator) -> Dictionary:
	var pool: Array = []
	for m in cfg.modules.values():
		var allowed: Array = m.get("allowed_qualities", [])
		if allowed.has(quality):
			pool.append(m)
	if pool.is_empty():
		return {}
	return pool[rng.randi_range(0, pool.size() - 1)]
