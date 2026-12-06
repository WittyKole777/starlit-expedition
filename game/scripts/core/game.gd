extends Node
## GameFacade：用例编排、自动挂机、离线结算、事务保存。
## 表现层只读这里的数据并调用这里的方法，不直接改状态。

signal changed
signal logged(text: String)

const ConfigDB := preload("res://scripts/core/config_db.gd")
const ShipMath := preload("res://scripts/core/ship_math.gd")
const Production := preload("res://scripts/core/production.gd")
const Offline := preload("res://scripts/core/offline.gd")
const Loadout := preload("res://scripts/core/loadout.gd")
const ZoneSvc := preload("res://scripts/core/zone.gd")
const EventSvc := preload("res://scripts/core/events.gd")
const SaveSvc := preload("res://scripts/core/save.gd")
const StateFactory := preload("res://scripts/core/state_factory.gd")
const Analytics := preload("res://scripts/core/analytics.gd")
const AnalyticsOutbox := preload("res://scripts/core/analytics_outbox.gd")
const AnalyticsUploader := preload("res://scripts/core/analytics_uploader.gd")

var cfg
var ship
var prod
var offline
var loadout
var zone
var events
var saver
var analytics
var _outbox
var _uploader
var rng := RandomNumberGenerator.new()

var state: Dictionary = {}
var session_ready := false
var last_offline_report: Dictionary = {}

var _tick_accum := 0.0
var _save_accum := 0.0
var _node_dwell := 0.0
var _remainder := {"alloy": 0.0, "energy": 0.0, "data": 0.0}


func _ready() -> void:
	rng.randomize()
	cfg = ConfigDB.new()
	ship = ShipMath.new(cfg)
	prod = Production.new(cfg, ship)
	offline = Offline.new(cfg, prod)
	loadout = Loadout.new(cfg, ship)
	zone = ZoneSvc.new(cfg, prod)
	events = EventSvc.new(cfg, prod, ship)
	saver = SaveSvc.new()
	analytics = Analytics.new()
	_outbox = AnalyticsOutbox.new()
	_outbox.prefix = analytics.prefix
	_outbox.outbox_path = "%s/outbox.json" % analytics.prefix
	_outbox.stats_path = "%s/stats.json" % analytics.prefix
	_outbox.max_size = int(analytics.config.get("outbox_max", 500))
	_outbox.ttl_ms = int(analytics.config.get("outbox_ttl_ms", 86400000))
	analytics.attach_outbox(_outbox)
	_uploader = AnalyticsUploader.new()
	_uploader.configure(analytics.config, _outbox)
	add_child(_uploader)

	for e in cfg.self_check():
		push_warning("配置校验: " + str(e))

	load_or_new()
	analytics.track("app_launch", {"cold_warm": "COLD", "result": "SUCCESS"})


func _process(delta: float) -> void:
	if not session_ready:
		return
	_tick_accum += delta
	if _tick_accum >= 1.0:
		var secs := int(_tick_accum)
		_tick_accum -= float(secs)
		_advance_online(secs)
		_save_accum += float(secs)
		if _save_accum >= 30.0:
			_save_accum = 0.0
			save_now()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		flush()


func load_or_new() -> void:
	var env: Dictionary = saver.load_best()
	if env.is_empty():
		state = StateFactory.new_state(cfg)
		StateFactory.install_starter_kit(cfg, state, rng)
		_log("新档已创建：Z1 初始装备已就位。")
	else:
		state = StateFactory.normalize(env["payload"], cfg)
		_log("已读取存档 revision=%d。" % int(state["revision"]))
	session_ready = true
	_sync_analytics()
	_start_session()


func _sync_analytics() -> void:
	analytics.ctx["config_version"] = "cfg_v%d" % int(cfg.table_version)
	analytics.ctx["schema_version"] = int(state.get("schema_version", 1))
	analytics.ctx["player_id"] = str(state.get("player_id", ""))
	var created := int(state.get("created_at_ms", 0))
	if created > 0:
		analytics.ctx["install_days"] = maxi(0, int((StateFactory.now_ms() - created) / 86400000))
	analytics.set_consent(bool(state.get("settings", {}).get("privacy_consent", false)))
	if analytics.consent and analytics.upload_enabled and _uploader != null:
		_uploader.set_active(true)


func privacy_needs_prompt() -> bool:
	## 玩家是否尚未对隐私收集做出明确决定（首次启动需弹窗）。
	if state.is_empty():
		return false
	return not bool(state.get("settings", {}).get("privacy_consent_decided", false))


func set_analytics_consent(v: bool) -> void:
	state["settings"]["privacy_consent"] = v
	state["settings"]["privacy_consent_decided"] = true
	analytics.set_consent(v)
	save_now()
	changed.emit()


func resolve_privacy_consent(granted: bool) -> void:
	## 首次启动隐私弹窗的最终决定：同意才开启埋点并补记本次启动事件，拒绝仍可游玩。
	state["settings"]["privacy_consent_decided"] = true
	state["settings"]["privacy_consent"] = granted
	analytics.set_consent(granted)
	if granted and analytics.upload_enabled and _uploader != null:
		_uploader.set_active(true)
	if granted:
		# 本次启动时因尚未同意而被跳过的事件，在同意后补记一次。
		analytics.track("app_launch", {"cold_warm": "COLD", "result": "SUCCESS"})
		analytics.track("session_start", {"from": "COLD", "pending": state.get("pending_settlement", null) != null})
	save_now()
	changed.emit()


func _start_session() -> void:
	var now := StateFactory.now_ms()
	state["last_seen_at_ms"] = now
	var plan: Dictionary = offline.settle(state, now)
	match str(plan.get("kind", "")):
		"NEW_SETTLEMENT":
			var p: Dictionary = plan["pending"]
			state["last_settled_at_ms"] = int(plan["next_last_settled_at_ms"])
			# 不足 1 分钟的离线直接静默入账，避免每次启动都弹窗。
			if int(p["capped_ms"]) < 60000:
				for r in ["alloy", "energy", "data"]:
					state["resources"][r] = int(state["resources"][r]) + int(p["resource_delta"].get(r, 0))
				state["last_claimed_settlement_id"] = str(p["settlement_id"])
				_log("短暂离线收益已自动计入。")
			else:
				state["pending_settlement"] = p
				last_offline_report = p
				_log("离线结算已生成：%s" % _fmt_duration(int(p["capped_ms"])))
				analytics.track("offline_report_shown", {
					"settlement_id": str(p["settlement_id"]),
					"actual_ms": int(p["elapsed_ms"]),
					"counted_ms": int(p["capped_ms"]),
					"is_capped": int(p["elapsed_ms"]) > int(p["capped_ms"]),
					"zone_id": str(p["zone_id"]),
					"node_id": str(p["node_id"]),
					"settle_ms": 0,
					"rewards": p["resource_delta"]
				})
		"EXISTING_PENDING":
			last_offline_report = plan["pending"]
			_log("恢复未领取的离线结算单。")
		"CLOCK_ROLLBACK":
			_log("检测到时间回拨：本次离线收益为 0。")
		"INITIALIZE_FIRST_LOGIN":
			state["last_settled_at_ms"] = now
		"NO_OFFLINE_TIME":
			state["last_settled_at_ms"] = now
	events.ensure(state, rng)
	analytics.track("session_start", {"from": "COLD", "pending": state.get("pending_settlement", null) != null})
	save_now()
	changed.emit()


func _advance_online(seconds: int) -> void:
	var d: Dictionary = ship.derived(state)
	if not bool(d["can_produce"]):
		return
	var zid := str(state["zone_progress"]["current_zone"])
	var nid := str(state["zone_progress"]["current_node"])
	var rates: Dictionary = prod.rates_per_min(state, zid, nid, "ONLINE")
	var caps: Dictionary = ship.cargo_capacity(state)
	var res: Dictionary = state["resources"]
	var changed_any := false
	for r in ["alloy", "energy", "data"]:
		var exact := float(rates[r]) / 60.0 * float(seconds) + float(_remainder[r])
		var whole := int(floor(exact))
		_remainder[r] = exact - float(whole)
		if whole <= 0:
			continue
		var free := maxi(0, int(caps[r]) - int(res[r]))
		var accepted := mini(whole, free)
		if accepted > 0:
			res[r] = int(res[r]) + accepted
			changed_any = true
		_remainder[r] = 0.0 if free <= 0 else _remainder[r]

	# 节点清剿：战力达标后需在节点停留 5 秒。
	var cleared: Dictionary = zone.try_clear_node(state)
	if bool(cleared.get("cleared", false)):
		_node_dwell = 0.0
		_log("节点已清剿：%s" % str(cleared["node_id"]))
		changed_any = true
	elif ship.derived(state)["can_produce"]:
		_node_dwell += float(seconds)
		if _node_dwell >= 5.0:
			var again: Dictionary = zone.try_clear_node(state)
			if bool(again.get("cleared", false)):
				_node_dwell = 0.0
				_log("节点已清剿：%s" % str(again["node_id"]))
				changed_any = true
	if changed_any:
		changed.emit()


func save_now() -> Dictionary:
	if state.is_empty():
		return {"ok": false}
	state["last_seen_at_ms"] = StateFactory.now_ms()
	var r: Dictionary = saver.save(state)
	if not bool(r.get("ok", false)) and analytics != null:
		analytics.track("save_failed", {"error": str(r.get("error", ""))})
	return r


func flush() -> void:
	save_now()
	if _uploader != null:
		_uploader.flush_now()
	if _outbox != null:
		_outbox.save()
	if analytics != null:
		analytics.flush()


func now_ms() -> int:
	return StateFactory.now_ms()


# ---------- 查询 ----------

func derived() -> Dictionary:
	return ship.derived(state)


func rates(context: String = "ONLINE") -> Dictionary:
	var zp: Dictionary = state["zone_progress"]
	return prod.rates_per_min(state, str(zp["current_zone"]), str(zp["current_node"]), context)


func pending() -> Dictionary:
	var p = state.get("pending_settlement", null)
	return p if p != null else {}


func active_event() -> Dictionary:
	var ae = state["event_state"].get("active_event", null)
	if ae == null:
		return {}
	var conf: Dictionary = events.active_config(state)
	return {"instance": ae, "config": conf}


func current_zone_config() -> Dictionary:
	return cfg.zone_of(str(state["zone_progress"]["current_zone"]))


func next_zone() -> String:
	return zone.next_zone_id(state)


func zones_view() -> Array:
	var out: Array = []
	for zid in ["Z1", "Z2", "Z3", "Z4", "Z5"]:
		var z: Dictionary = cfg.zone_of(zid)
		if z.is_empty():
			continue
		var st: Dictionary = state["zone_progress"]["zones"].get(zid, {"unlocked": false, "boss_cleared": false, "cleared": []})
		out.append({
			"zone_id": zid, "name": str(z["name"]),
			"unlocked": bool(st.get("unlocked", false)),
			"boss_cleared": bool(st.get("boss_cleared", false)),
			"current": zid == str(state["zone_progress"]["current_zone"]),
			"recommended_cp": int(z.get("recommended_cp", 0)),
			"scope": str(z.get("scope", "MVP"))
		})
	return out


func nodes_view() -> Array:
	var zid := str(state["zone_progress"]["current_zone"])
	var out: Array = []
	for n in cfg.zone_of(zid).get("nodes", []):
		var nid := str(n["node_id"])
		out.append({
			"node_id": nid, "name": str(n["name"]), "index": int(n["index"]),
			"recommended_cp": int(n["recommended_cp"]),
			"enemy_strength": int(n["enemy_strength"]),
			"is_boss": bool(n.get("is_boss", false)),
			"scanned": zone.is_scanned(state, zid, nid),
			"cleared": zone.is_cleared(state, zid, nid),
			"current": nid == str(state["zone_progress"]["current_node"]),
			"scan_cost": int(n.get("scan_energy_cost", 0))
		})
	return out


func slots_view() -> Array:
	var out: Array = []
	for s in state["slots"]:
		var row := {
			"slot_id": str(s["slot_id"]), "slot_type": str(s["slot_type"]),
			"unlocked": bool(s["unlocked"]), "unlock_data": int(s.get("unlock_data", 0)),
			"unlock_node": str(s.get("unlock_node", "")),
			"instance": {}, "module": {}, "power": 0
		}
		var iid := str(s.get("module_instance_id", ""))
		if iid != "":
			var inst: Dictionary = loadout.find_instance(state, iid)
			if not inst.is_empty():
				row["instance"] = inst
				row["module"] = cfg.module_of(str(inst["module_id"]))
				row["power"] = ship.final_power(inst)
		out.append(row)
	return out


func inventory_view() -> Array:
	var out: Array = []
	for it in state["inventory"]:
		var m: Dictionary = cfg.module_of(str(it["module_id"]))
		var owner: String = loadout.owner_slot_id(state, str(it["instance_id"]))
		var affix_texts: Array = []
		for a in it.get("rolled_affixes", []):
			var ad: Dictionary = cfg.affix_of(str(a["affix_id"]))
			var val := int(a["final_value"])
			var txt: String = "%s +%s%s" % [str(ad.get("name", a["affix_id"])), ("%.1f" % (float(val) / 100.0)) if str(ad.get("value_type", "BP")) == "BP" else str(val), "%" if str(ad.get("value_type", "BP")) == "BP" else ""]
			affix_texts.append(txt)
		out.append({
			"instance_id": str(it["instance_id"]), "module_id": str(it["module_id"]),
			"name": str(m.get("name", it["module_id"])),
			"quality": str(it["quality"]), "level": int(it["level"]),
			"module_type": str(m.get("module_type", "")), "slot_type": str(m.get("slot_type", "")),
			"power": ship.final_power(it), "equipped": owner != "",
			"affixes": affix_texts,
			"upgrade_cost": cfg.cost_of(int(it["level"]) + 1)
		})
	return out


func format_resources() -> String:
	var r: Dictionary = state["resources"]
	return "合金 %s   能源 %s   数据 %s" % [_num(int(r["alloy"])), _num(int(r["energy"])), _num(int(r["data"]))]


# ---------- 操作 ----------

func claim_offline(settlement_id: String) -> Dictionary:
	var r: Dictionary = offline.claim(state, settlement_id)
	if not bool(r.get("ok", false)):
		return r
	if bool(r.get("already_claimed", false)):
		last_offline_report = {}
		return r
	last_offline_report = {}
	save_now()
	var d: Dictionary = r["applied"]
	_log("已领取离线收益：%d/%d/%d" % [int(d["alloy"]), int(d["energy"]), int(d["data"])])
	analytics.track("offline_report_claimed", {
		"settlement_id": settlement_id,
		"alloy": int(d["alloy"]), "energy": int(d["energy"]), "data": int(d["data"])
	})
	changed.emit()
	return r


func equip(iid: String, slot_id: String) -> Dictionary:
	var r: Dictionary = loadout.equip(state, iid, slot_id)
	if bool(r.get("ok", false)):
		var inst: Dictionary = loadout.find_instance(state, iid)
		analytics.track("module_equip", {
			"module_id": str(inst.get("module_id", "")),
			"quality": str(inst.get("quality", "")),
			"slot_id": slot_id,
			"power_after": int(r.get("power", 0)),
			"cp_after": int(float(r.get("cp", 0.0)))
		})
		save_now()
		changed.emit()
	return r


func unequip(slot_id: String) -> Dictionary:
	var r: Dictionary = loadout.unequip(state, slot_id)
	if bool(r.get("ok", false)):
		save_now()
		changed.emit()
	return r


func upgrade(iid: String) -> Dictionary:
	var r: Dictionary = loadout.upgrade(state, iid)
	if bool(r.get("ok", false)):
		var inst: Dictionary = loadout.find_instance(state, iid)
		analytics.track("module_upgrade", {
			"module_id": str(inst.get("module_id", "")),
			"to_level": int(r.get("level", 1)),
			"cost": r.get("cost", {})
		})
		save_now()
		_log("模块升级至 Lv%d。" % int(r["level"]))
		changed.emit()
	return r


func reactor_upgrade() -> Dictionary:
	var r: Dictionary = loadout.reactor_upgrade(state)
	if bool(r.get("ok", false)):
		analytics.track("reactor_upgrade", {"to_level": int(r.get("level", 0)), "cost": r.get("cost", {})})
		save_now()
		_log("反应堆升级至 Lv%d。" % int(r["level"]))
		changed.emit()
	return r


func unlock_slot(slot_id: String) -> Dictionary:
	var r: Dictionary = loadout.unlock_slot(state, slot_id)
	if bool(r.get("ok", false)):
		analytics.track("slot_unlock", {"slot_id": slot_id, "cost_data": int(r.get("cost_data", 0))})
		save_now()
		_log("槽位已解锁：%s" % slot_id)
		changed.emit()
	return r


func scan(node_id: String) -> Dictionary:
	var r: Dictionary = zone.scan(state, node_id)
	if bool(r.get("ok", false)):
		save_now()
		_log("扫描成功：%s（能源 -%d）" % [node_id, int(r["cost_energy"])])
		changed.emit()
	return r


func select_node(node_id: String) -> Dictionary:
	var r: Dictionary = zone.select_node(state, node_id)
	if bool(r.get("ok", false)):
		_node_dwell = 0.0
		_remainder = {"alloy": 0.0, "energy": 0.0, "data": 0.0}
		save_now()
		changed.emit()
	return r


func challenge_boss() -> Dictionary:
	var r: Dictionary = zone.challenge_boss(state, rng)
	if bool(r.get("ok", false)):
		if bool(r.get("win", false)) and r.has("drop"):
			var drop: Dictionary = r["drop"]
			var iid := "mi_%012d" % (int(state["inventory"].size()) + 1)
			var inst: Dictionary = StateFactory.make_instance(cfg, str(drop["module_id"]), str(drop["quality"]), rng, iid)
			state["inventory"].append(inst)
			StateFactory.rebuild_index(state)
			r["instance_id"] = iid
		save_now()
		analytics.track("boss_challenge", {
			"zone_id": str(state["zone_progress"]["current_zone"]),
			"win": bool(r.get("win", false)),
			"chance": float(r.get("chance", 0.0)),
			"cp_effective": int(r.get("cp_effective", 0))
		})
		_log("Boss 挑战：%s（胜率 %d%%）" % ["胜利" if bool(r.get("win", false)) else "失败", int(float(r["chance"]) * 100.0)])
		changed.emit()
	return r


func unlock_zone(zone_id: String) -> Dictionary:
	var r: Dictionary = zone.unlock_zone(state, zone_id)
	if bool(r.get("ok", false)):
		_node_dwell = 0.0
		analytics.track("zone_unlock", {"zone_id": zone_id, "cp": int(derived()["cp_int"])})
		save_now()
		_log("星区已解锁：%s" % zone_id)
		changed.emit()
	return r


func resolve_event(option_id: String) -> Dictionary:
	var r: Dictionary = events.resolve(state, option_id, rng)
	if bool(r.get("ok", false)):
		var gained: Dictionary = r.get("gained", {})
		if gained.get("module", {}).size() > 0:
			var md: Dictionary = gained["module"]
			var iid := "mi_%012d" % (int(state["inventory"].size()) + 1)
			var inst: Dictionary = StateFactory.make_instance(cfg, str(md["module_id"]), str(md["quality"]), rng, iid)
			state["inventory"].append(inst)
			StateFactory.rebuild_index(state)
		save_now()
		_log("事件结果：%s" % str(r.get("text", "")))
		analytics.track("event_resolved", {
			"event_id": str(r.get("event_name", "")),
			"option_id": option_id,
			"success": bool(r.get("success", false)),
			"action": str(r.get("action", "")),
			"gained": r.get("gained", {})
		})
		events.ensure(state, rng)
		save_now()
		changed.emit()
	return r


func reset_game() -> void:
	saver.wipe()
	state = StateFactory.new_state(cfg)
	StateFactory.install_starter_kit(cfg, state, rng)
	_remainder = {"alloy": 0.0, "energy": 0.0, "data": 0.0}
	_node_dwell = 0.0
	save_now()
	events.ensure(state, rng)
	save_now()
	_log("已重置存档。")
	changed.emit()


func debug_grant(alloy: int, energy: int, data: int) -> void:
	state["resources"]["alloy"] = int(state["resources"]["alloy"]) + alloy
	state["resources"]["energy"] = int(state["resources"]["energy"]) + energy
	state["resources"]["data"] = int(state["resources"]["data"]) + data
	save_now()
	changed.emit()


# ---------- 工具 ----------

func _log(text: String) -> void:
	logged.emit(text)


func _fmt_duration(ms: int) -> String:
	var h := ms / 3600000
	var m := (ms % 3600000) / 60000
	return "%d 小时 %d 分" % [h, m]


func _num(v: int) -> String:
	var s := str(v)
	var out := ""
	var c := 0
	for i in range(s.length() - 1, -1, -1):
		out = s[i] + out
		c += 1
		if c % 3 == 0 and i > 0:
			out = "," + out
	return out
