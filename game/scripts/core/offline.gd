extends RefCounted
## 离线结算纯逻辑：不读系统时间、不写存档、不触发事件。
## 铁律：不乘在线 1.15；不加星尘；整段只在最后向下取整一次。

var cfg
var prod

func _init(config, production) -> void:
	cfg = config
	prod = production


func settle(state: Dictionary, now_ms: int) -> Dictionary:
	if state.get("pending_settlement", null) != null:
		return {"kind": "EXISTING_PENDING", "pending": state["pending_settlement"]}

	var created := int(state.get("created_at_ms", 0))
	var from_ms := int(state.get("last_settled_at_ms", 0))
	if created == 0 or from_ms == 0:
		return {"kind": "INITIALIZE_FIRST_LOGIN", "next_last_settled_at_ms": now_ms}

	var raw := now_ms - from_ms
	if raw <= 0:
		return {
			"kind": "CLOCK_ROLLBACK" if raw < 0 else "NO_OFFLINE_TIME",
			"elapsed_ms": 0,
			"next_last_settled_at_ms": from_ms,
			"trust": "SUSPECT" if raw < 0 else "UNVERIFIED"
		}

	var zp: Dictionary = state.get("zone_progress", {})
	var zone_id := str(zp.get("current_zone", "Z1"))
	var node_id := str(zp.get("current_node", "Z1N1"))
	var zone: Dictionary = cfg.zone_of(zone_id)
	var cap_h := int(zone.get("offline_cap_hours", 12))
	var cap_ms := cap_h * 3600000
	var capped := mini(raw, cap_ms)

	var rates: Dictionary = prod.rates_per_min(state, zone_id, node_id, "OFFLINE")
	var delta := {"alloy": 0, "energy": 0, "data": 0, "stardust": 0}
	for res in ["alloy", "energy", "data"]:
		var v := float(rates[res]) * float(capped) / 60000.0
		delta[res] = int(floor(v + 1e-6))

	var pending := {
		"settlement_id": "stl_%d_%d" % [now_ms, int(state.get("revision", 0))],
		"from_ms": from_ms,
		"to_ms": now_ms,
		"elapsed_ms": raw,
		"capped_ms": capped,
		"zone_id": zone_id,
		"node_id": node_id,
		"resource_delta": delta,
		"trust": "UNVERIFIED",
		"source": "LOCAL",
		"created_at_ms": now_ms
	}
	return {
		"kind": "NEW_SETTLEMENT",
		"pending": pending,
		"next_last_settled_at_ms": now_ms
	}


## 领取结算单：幂等。重复领取返回 already_claimed 且不重复加资源。
func claim(state: Dictionary, settlement_id: String) -> Dictionary:
	var p = state.get("pending_settlement", null)
	if p == null:
		if str(state.get("last_claimed_settlement_id", "")) == settlement_id:
			return {"ok": true, "already_claimed": true, "applied": {"alloy": 0, "energy": 0, "data": 0}}
		return {"ok": false, "reason": "SETTLEMENT_NOT_FOUND"}
	if str(p["settlement_id"]) != settlement_id:
		return {"ok": false, "reason": "SETTLEMENT_ID_MISMATCH"}
	var applied := {"alloy": 0, "energy": 0, "data": 0}
	for r in ["alloy", "energy", "data"]:
		var add := int(p["resource_delta"].get(r, 0))
		applied[r] = add
		state["resources"][r] = int(state["resources"][r]) + add
	state["pending_settlement"] = null
	state["last_claimed_settlement_id"] = settlement_id
	state["revision"] = int(state.get("revision", 0)) + 1
	return {"ok": true, "already_claimed": false, "applied": applied}
