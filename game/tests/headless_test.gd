extends SceneTree
## 无头验收测试：配置、离线公式、采集连乘、电力约束、存档往返、事件。
## 运行：godot --headless --path game --script res://tests/headless_test.gd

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

var cfg
var ship
var prod
var offline
var loadout
var rng := RandomNumberGenerator.new()
var failures := 0
var checks := 0


func _initialize() -> void:
	cfg = ConfigDB.new()
	ship = ShipMath.new(cfg)
	prod = Production.new(cfg, ship)
	offline = Offline.new(cfg, prod)
	loadout = Loadout.new(cfg, ship)
	rng.seed = 20261205

	print("=== 星渊远征 · 无头验收 ===")
	_test_config()
	_test_costs()
	_test_offline_8h()
	_test_offline_24h_cap()
	_test_claim_idempotent()
	_test_two_mining_lasers()
	_test_online_8h()
	_test_over_power()
	_test_combat_resistance()
	_test_conditional_affix()
	_test_analytics()
	_test_privacy_consent_flow()
	_test_privacy_normalize_defaults()
	_test_outbox()
	_test_replace_net_power()
	_test_save_roundtrip()
	_test_event_bypass()
	_test_p0_closure()
	_test_ascension_absent()

	print("=== 通过 %d / %d，失败 %d ===" % [checks - failures, checks, failures])
	quit(0 if failures == 0 else 1)


func _check(cond: bool, name: String, detail: String = "") -> void:
	checks += 1
	if cond:
		print("[PASS] " + name)
	else:
		failures += 1
		print("[FAIL] " + name + ("  -> " + detail if detail != "" else ""))


func _base_state() -> Dictionary:
	var s := StateFactory.new_state(cfg)
	StateFactory.install_starter_kit(cfg, s, rng)
	# 卸下采矿激光，回到“无采集”基准
	for slot in s["slots"]:
		if str(slot["slot_id"]) == "slot_special_01":
			slot["module_instance_id"] = ""
	StateFactory.rebuild_index(s)
	return s


func _test_config() -> void:
	var errs: Array = cfg.self_check()
	_check(errs.is_empty(), "配置自检无错误", str(errs))
	_check(cfg.zones.size() == 5, "星区 5 个", str(cfg.zones.size()))
	_check(cfg.modules.size() == 20, "模块 20 个", str(cfg.modules.size()))


func _test_costs() -> void:
	var c: Dictionary = cfg.cost_of(2)
	_check(int(c["alloy"]) == 10000 and int(c["energy"]) == 4000 and int(c["data"]) == 1000,
		"Lv2 成本 10000/4000/1000", str(c))


func _test_offline_8h() -> void:
	var s := _base_state()
	s["created_at_ms"] = 1000000
	s["last_settled_at_ms"] = 1000000
	var now := 1000000 + 8 * 3600 * 1000
	var plan: Dictionary = offline.settle(s, now)
	var d: Dictionary = plan["pending"]["resource_delta"]
	_check(int(d["alloy"]) == 15600 and int(d["energy"]) == 6240 and int(d["data"]) == 1560,
		"离线 8h = 15600/6240/1560", str(d))
	_check(int(d["stardust"]) == 0, "离线不产星尘", str(d["stardust"]))
	_check(int(plan["pending"]["capped_ms"]) == now - 1000000, "8h 未触发上限")


func _test_offline_24h_cap() -> void:
	var s := _base_state()
	s["created_at_ms"] = 1000000
	s["last_settled_at_ms"] = 1000000
	var now := 1000000 + 24 * 3600 * 1000
	var plan: Dictionary = offline.settle(s, now)
	var d: Dictionary = plan["pending"]["resource_delta"]
	_check(int(d["alloy"]) == 23400 and int(d["energy"]) == 9360 and int(d["data"]) == 2340,
		"离线 24h 封顶 12h = 23400/9360/2340", str(d))
	_check(int(plan["pending"]["capped_ms"]) == 12 * 3600 * 1000, "capped_ms = 12h")


func _test_claim_idempotent() -> void:
	var s := _base_state()
	s["created_at_ms"] = 1000000
	s["last_settled_at_ms"] = 1000000
	var plan: Dictionary = offline.settle(s, 1000000 + 8 * 3600 * 1000)
	s["pending_settlement"] = plan["pending"]
	var again: Dictionary = offline.settle(s, 1000000 + 9 * 3600 * 1000)
	_check(str(again.get("kind", "")) == "EXISTING_PENDING", "待领取时不重复生成")
	var sid := str(plan["pending"]["settlement_id"])
	var c1: Dictionary = offline.claim(s, sid)
	_check(bool(c1["ok"]) and not bool(c1["already_claimed"]), "首次领取成功")
	_check(int(s["resources"]["alloy"]) == 15600, "领取入账 15600", str(s["resources"]["alloy"]))
	var c2: Dictionary = offline.claim(s, sid)
	_check(bool(c2["ok"]) and bool(c2["already_claimed"]), "重复领取幂等")
	_check(int(s["resources"]["alloy"]) == 15600, "重复领取不重复加资源", str(s["resources"]["alloy"]))


func _test_two_mining_lasers() -> void:
	var s := StateFactory.new_state(cfg)
	StateFactory.install_starter_kit(cfg, s, rng)
	for slot in s["slots"]:
		if str(slot["slot_id"]) == "slot_special_02":
			slot["unlocked"] = true
	var iid := "mi_second_mining"
	s["inventory"].append(StateFactory.make_instance(cfg, "MOD_MINING_LASER", "WHITE", rng, iid))
	for slot in s["slots"]:
		if str(slot["slot_id"]) == "slot_special_02":
			slot["module_instance_id"] = iid
	StateFactory.rebuild_index(s)
	s["created_at_ms"] = 1000000
	s["last_settled_at_ms"] = 1000000
	var plan: Dictionary = offline.settle(s, 1000000 + 8 * 3600 * 1000)
	var d: Dictionary = plan["pending"]["resource_delta"]
	_check(int(d["alloy"]) == 18195, "双采矿离线 8h 合金 = 18195", str(d["alloy"]))
	var gather: Dictionary = ship.gather_factors(s, "OFFLINE")
	_check(abs(float(gather["alloy"]) - 1.1664) < 0.0001, "采集倍率 1.08×1.08=1.1664", str(gather["alloy"]))


func _test_online_8h() -> void:
	var s := _base_state()
	var rates: Dictionary = prod.rates_per_min(s, "Z1", "Z1N1", "ONLINE")
	var alloy := int(floor(float(rates["alloy"]) * 480.0 + 1e-6))
	_check(alloy == 27600, "在线 8h 合金 = 27600", str(alloy))
	_check(abs(float(rates["alloy"]) - 57.5) < 0.001, "在线速率 57.5/分钟", str(rates["alloy"]))


func _test_over_power() -> void:
	var s := StateFactory.new_state(cfg)
	# 反应堆 Lv0 → 50 电；装满高功耗件必超
	var modules := ["MOD_KINETIC_CANNON_MK2", "MOD_ENERGY_LASER_MK2", "MOD_STANDARD_SHIELD_MK2", "MOD_STANDARD_ENGINE_MK2", "MOD_MINING_LASER", "MOD_AI_CORE"]
	var slots := ["slot_weapon_01", "slot_weapon_02", "slot_shield_01", "slot_engine_01", "slot_special_01", "slot_core_01"]
	for slot in s["slots"]:
		slot["unlocked"] = true
	var n := 0
	for m in modules:
		var iid := "mi_op_%d" % n
		n += 1
		s["inventory"].append(StateFactory.make_instance(cfg, m, "WHITE", rng, iid))
		for slot in s["slots"]:
			if str(slot["slot_id"]) == slots[n - 1]:
				slot["module_instance_id"] = iid
	StateFactory.rebuild_index(s)
	var d: Dictionary = ship.derived(s)
	_check(int(d["total_power"]) > int(d["reactor_output"]), "构造超电 Build", "%d/%d" % [int(d["total_power"]), int(d["reactor_output"])])
	var p: Dictionary = loadout.preview(s, "mi_op_0", "slot_weapon_02")
	_check(not bool(p["ok"]), "超电预览拒绝")
	_check(p["reasons"].has("OVER_POWER"), "拒绝原因为 OVER_POWER", str(p["reasons"]))


func _single_weapon_state() -> Dictionary:
	var s := StateFactory.new_state(cfg)
	s["inventory"].append(StateFactory.make_instance(cfg, "MOD_KINETIC_CANNON", "WHITE", rng, "mi_w1"))
	for slot in s["slots"]:
		if str(slot["slot_id"]) == "slot_weapon_01":
			slot["module_instance_id"] = "mi_w1"
	StateFactory.rebuild_index(s)
	return s


func _test_combat_resistance() -> void:
	var s := _single_weapon_state()
	var z1: Dictionary = cfg.boss_of("BOSS_Z1_GATEKEEPER")
	var c1: Dictionary = ship.combat_cp(s, z1["tags"], z1["resistances"])
	_check(int(c1["cp_int"]) == 48, "Z1 动能增伤 20% → CP 48", str(c1["cp_int"]))
	var z3: Dictionary = cfg.boss_of("BOSS_Z3_DEEP_WATCHER")
	var c3: Dictionary = ship.combat_cp(s, z3["tags"], z3["resistances"])
	_check(int(c3["cp_int"]) == 34, "Z3 动能减伤 15% → CP 34", str(c3["cp_int"]))


func _test_conditional_affix() -> void:
	var s := _single_weapon_state()
	s["inventory"][0]["rolled_affixes"].append({
		"affix_id": "AFF_DMG_VS_FAST", "kind": "RANDOM", "base_roll": 1000, "final_value": 1000
	})
	var z1: Dictionary = cfg.boss_of("BOSS_Z1_GATEKEEPER")
	var c1: Dictionary = ship.combat_cp(s, z1["tags"], z1["resistances"])
	_check(int(c1["cp_int"]) == 48, "非 FAST 目标不吃条件词条", str(c1["cp_int"]))
	var z3: Dictionary = cfg.boss_of("BOSS_Z3_DEEP_WATCHER")
	var c3: Dictionary = ship.combat_cp(s, z3["tags"], z3["resistances"])
	_check(int(c3["cp_int"]) == 37, "FAST 目标条件词条生效 → CP 37", str(c3["cp_int"]))
	_check(not c3["notes"].is_empty(), "战斗修正说明非空")


func _test_analytics() -> void:
	var a := Analytics.new()
	a.prefix = "user://test_analytics"
	a.wipe()
	_check(not a.track("offline_report_shown", {"settlement_id": "s1"}), "未同意不记录埋点")
	a.set_consent(true)
	_check(a.track("offline_report_shown", {"settlement_id": "s1", "actual_ms": 28800000}), "同意后记录埋点")
	_check(a.queued() == 1, "队列计数 1", str(a.queued()))
	a.flush()
	var path := "user://test_analytics/events-%s.jsonl" % Time.get_date_string_from_system()
	_check(FileAccess.file_exists(path), "埋点 JSONL 已落盘")
	if FileAccess.file_exists(path):
		var txt := FileAccess.get_file_as_string(path)
		_check(txt.contains("offline_report_shown") and txt.contains("s1"), "事件名与参数写入")
	a.wipe()


func _test_replace_net_power() -> void:
	var s := _base_state()
	for slot in s["slots"]:
		if str(slot["slot_id"]) == "slot_weapon_02":
			slot["unlocked"] = true
	var iid := "mi_new_weapon"
	s["inventory"].append(StateFactory.make_instance(cfg, "MOD_ENERGY_LASER", "GREEN", rng, iid))
	StateFactory.rebuild_index(s)
	var before: Dictionary = ship.derived(s)
	var p: Dictionary = loadout.preview(s, iid, "slot_weapon_01")
	# 替换：旧件 10 电，新件 ceil(10×1.3)=13
	_check(int(p["power_after"]) == int(before["total_power"]) - 10 + 13,
		"替换净功耗 = 旧 -10 + 新 13", "%d -> %d" % [int(before["total_power"]), int(p["power_after"])])
	_check(bool(p["ok"]), "替换电力合法")


func _test_save_roundtrip() -> void:
	var saver := SaveSvc.new()
	saver.prefix = "user://test_save"
	saver.wipe()
	var s := _base_state()
	s["resources"]["alloy"] = 12345
	var w: Dictionary = saver.save(s)
	_check(bool(w.get("ok", false)), "存档写入成功", str(w))
	var env: Dictionary = saver.load_best()
	_check(not env.is_empty(), "存档读取成功")
	if not env.is_empty():
		_check(int(env["payload"]["resources"]["alloy"]) == 12345, "资源往返一致")
		_check(int(env["revision"]) == int(s["revision"]), "revision 一致")
	saver.wipe()


func _test_event_bypass() -> void:
	var ev := EventSvc.new(cfg, prod, ship)
	var s := _base_state()
	ev.ensure(s, rng)
	var ae = s["event_state"]["active_event"]
	_check(ae != null, "上线保底事件已生成")
	if ae == null:
		return
	var before := int(s["resources"]["alloy"])
	var r: Dictionary = ev.resolve(s, "OPT_BYPASS", rng)
	_check(bool(r.get("ok", false)), "绕行选项可结算", str(r))
	_check(int(s["resources"]["alloy"]) > before, "绕行发放合金", str(s["resources"]["alloy"]))
	_check(s["event_state"]["active_event"] == null, "事件已清除")


func _test_p0_closure() -> void:
	# P0 六步闭环：在线产出 → 离线领取 → 改装变强 → 节点推进 → Boss → 解锁 Z2 且产出更高。
	# 资源按测试存档口径给足，只验证「机制闭环」；经济节奏由离线用例与数值回归单独锁定。
	var zone := ZoneSvc.new(cfg, prod)
	var s := _base_state()
	s["resources"] = {"alloy": 0, "energy": 0, "data": 0, "stardust": 0}
	var t := int(s["created_at_ms"])

	var r1: Dictionary = prod.rates_per_min(s, "Z1", "Z1N1", "ONLINE")
	_check(float(r1["alloy"]) > 0.0 and float(r1["energy"]) > 0.0 and float(r1["data"]) > 0.0,
			"闭环① Z1N1 三资源均有在线产出", str(r1))

	# ② 离线 8h：65% 效率，合金 50/min × 0.65 × 480min = 15600。
	t += 8 * 3600 * 1000
	var plan: Dictionary = offline.settle(s, t)
	var pend: Variant = plan.get("pending", null)
	_check(pend != null, "闭环② 生成离线结算单")
	if pend != null:
		s["pending_settlement"] = pend
		s["last_settled_at_ms"] = int(plan["next_last_settled_at_ms"])
		var c: Dictionary = offline.claim(s, str(pend["settlement_id"]))
		_check(bool(c.get("ok", false)) and not bool(c.get("already_claimed", true)),
				"闭环② 离线收益领取成功", str(c))
		_check(int(s["resources"]["alloy"]) == 15600, "闭环② 离线 8h 合金 15600",
				str(s["resources"]["alloy"]))

	# ③ 改装：给足测试资源后升级，验证战力提升且不越电力红线。
	s["resources"] = {"alloy": 50000000, "energy": 20000000, "data": 10000000, "stardust": 0}
	var cp_before := float(ship.derived(s)["cp"])
	var guard := 0
	while float(ship.derived(s)["cp"]) < 420.0 and guard < 300:
		guard += 1
		if ship.reactor_output(s) - loadout.final_power_total(s) < 8:
			loadout.reactor_upgrade(s)
		for stype in ["WEAPON", "SHIELD", "CORE", "ENGINE"]:
			for sl in s["slots"]:
				if str(sl["slot_type"]) != stype:
					continue
				var iid := str(sl.get("module_instance_id", ""))
				if iid == "":
					continue
				loadout.upgrade(s, iid)
	var cp_after := float(ship.derived(s)["cp"])
	_check(cp_after > cp_before, "闭环③ 改装提升战力", "%.1f -> %.1f" % [cp_before, cp_after])
	_check(cp_after >= 420.0, "闭环③ 战力达到 Z1 Boss 门槛", "%.1f" % cp_after)
	_check(loadout.final_power_total(s) <= ship.reactor_output(s), "闭环③ 总功耗不超过反应堆",
			"%d/%d" % [loadout.final_power_total(s), ship.reactor_output(s)])

	# 节点推进：先清剿起点 Z1N1，再逐个「扫描 → 选中 → 挂机清剿」。
	var first_clear: Dictionary = zone.try_clear_node(s)
	_check(bool(first_clear.get("cleared", false)), "闭环④ 通关起点 Z1N1", str(first_clear))
	for nid in ["Z1N2", "Z1N3"]:
		var sc: Dictionary = zone.scan(s, nid)
		_check(bool(sc.get("ok", false)), "闭环④ 扫描 %s" % nid, str(sc))
		var sel: Dictionary = zone.select_node(s, nid)
		_check(bool(sel.get("ok", false)), "闭环④ 选中 %s" % nid, str(sel))
		var cl: Dictionary = zone.try_clear_node(s)
		_check(bool(cl.get("cleared", false)), "闭环④ 清剿 %s" % nid, str(cl))

	# Boss：先扫描 Boss 节点，再在线主动挑战。
	var sb: Dictionary = zone.scan(s, "Z1N4")
	_check(bool(sb.get("ok", false)), "闭环⑤ 扫描 Boss 节点", str(sb))
	var boss_win := false
	for _i in range(30):
		var br: Dictionary = zone.challenge_boss(s, rng)
		if bool(br.get("win", false)):
			boss_win = true
			break
	_check(boss_win, "闭环⑤ Z1 Boss 挑战成功")

	# 跃迁解锁 Z2：同事务扣数据/能源、切换星区，Z2N1 产出高于 Z1N1。
	var before_data := int(s["resources"]["data"])
	var before_energy := int(s["resources"]["energy"])
	var un: Dictionary = zone.unlock_zone(s, "Z2")
	_check(bool(un.get("ok", false)), "闭环⑥ 解锁 Z2", str(un))
	_check(int(s["resources"]["data"]) == before_data - 50, "闭环⑥ 扣除数据 50", str(s["resources"]["data"]))
	_check(int(s["resources"]["energy"]) == before_energy - 90, "闭环⑥ 扣除能源 90", str(s["resources"]["energy"]))
	_check(str(s["zone_progress"]["current_zone"]) == "Z2", "闭环⑥ 当前星区切换到 Z2")
	var r2: Dictionary = prod.rates_per_min(s, "Z2", "Z2N1", "ONLINE")
	_check(float(r2["alloy"]) > float(r1["alloy"]), "闭环⑥ Z2 产出高于 Z1",
			"%.1f vs %.1f" % [float(r2["alloy"]), float(r1["alloy"])])


func _test_ascension_absent() -> void:
	# MVP 不投放转生：配置与状态均无暗物质 / 转生字段
	var s := _base_state()
	_check(not s.has("ascension_count") and not s["resources"].has("dark_matter"), "MVP 无转生字段")


func _test_privacy_consent_flow() -> void:
	# 直接实例化 GameFacade（不进树、不写真实存档），验证首次启动隐私弹窗流程。
	var g := preload("res://scripts/core/game.gd").new()
	g.cfg = cfg
	g.rng = rng
	g.analytics = Analytics.new()
	g.analytics.prefix = "user://test_analytics"
	g.analytics.wipe()
	g.saver = SaveSvc.new()
	g.saver.prefix = "user://test_save_privacy"
	g.saver.wipe()
	g.state = StateFactory.new_state(cfg)
	StateFactory.install_starter_kit(cfg, g.state, rng)
	g.analytics.set_consent(bool(g.state["settings"].get("privacy_consent", false)))

	_check(g.privacy_needs_prompt(), "新档首次启动需弹窗")
	_check(not g.analytics.consent, "未决定前 analytics 关闭")
	g.resolve_privacy_consent(false)
	_check(not g.privacy_needs_prompt(), "拒绝后不再弹窗")
	_check(not g.analytics.consent, "拒绝后 analytics 仍关闭")
	_check(g.analytics.queued() == 0, "拒绝不记录任何事件", str(g.analytics.queued()))

	g.state["settings"]["privacy_consent_decided"] = false
	g.resolve_privacy_consent(true)
	_check(g.analytics.consent, "同意后 analytics 开启")
	_check(g.analytics.queued() >= 1, "同意后补记启动事件", str(g.analytics.queued()))
	g.saver.wipe()
	g.analytics.wipe()
	g.queue_free()


func _test_privacy_normalize_defaults() -> void:
	var s := _base_state()
	_check(s["settings"].has("privacy_consent_decided"), "新档含 decided 字段")
	_check(not bool(s["settings"]["privacy_consent_decided"]), "新档默认未决定")
	# 旧存档没有该字段：归一化补齐并视为未决定，触发一次补弹窗。
	var old: Dictionary = {"settings": {"privacy_consent": true}}
	old = StateFactory.normalize(old, cfg)
	_check(old["settings"].has("privacy_consent_decided"), "旧档归一化补齐 decided")
	_check(not bool(old["settings"]["privacy_consent_decided"]), "旧档未决定需补弹窗")
	old["settings"]["privacy_consent_decided"] = true
	old = StateFactory.normalize(old, cfg)
	_check(bool(old["settings"]["privacy_consent_decided"]), "已决定状态读档保留")


func _test_outbox() -> void:
	var now := int(Time.get_unix_time_from_system() * 1000.0)
	var ob := AnalyticsOutbox.new()
	ob.prefix = "user://test_outbox"
	ob.outbox_path = "user://test_outbox/outbox.json"
	ob.stats_path = "user://test_outbox/stats.json"
	ob.max_size = 3
	ob.ttl_ms = 0  # 容量测试关闭过期清理
	ob.wipe()
	ob.load_outbox()

	# 容量上限：push 4 条，溢出丢最旧并记 track_dropped
	for i in range(4):
		ob.push({"event_id": "e%d" % i, "event_name": "t", "occurred_at_ms": now + i})
	_check(ob.size() == 3, "outbox 容量上限 3", str(ob.size()))
	_check(ob.dropped_total >= 1, "溢出至少丢 1 条", str(ob.dropped_total))
	var has_drop := false
	for e in ob.events():
		if str(e.get("event_name", "")) == "track_dropped":
			has_drop = true
	_check(has_drop, "溢出生成 track_dropped 事件")

	# ack：上报成功移除并累计 sent
	ob.ack(2)
	_check(ob.size() <= 1, "ack 移除 2 条", str(ob.size()))
	_check(ob.sent_total == 2, "ack 累计 sent 2", str(ob.sent_total))

	# drop：失败丢弃并累计 dropped
	ob.drop(1, "UPLOAD_FAILED:HTTP_500")
	_check(ob.dropped_total >= 2, "drop 后累计 dropped >= 2", str(ob.dropped_total))
	var only_drop := true
	for e in ob.events():
		if str(e.get("event_name", "")) != "track_dropped":
			only_drop = false
	_check(only_drop, "drop 后队列仅剩 track_dropped")

	# 持久化往返：保存后新实例读回，顺序一致
	ob.wipe()
	for i in range(2):
		ob.push({"event_id": "p%d" % i, "event_name": "t", "occurred_at_ms": now + 100 + i})
	ob.save()
	var ob2 := AnalyticsOutbox.new()
	ob2.prefix = "user://test_outbox"
	ob2.outbox_path = "user://test_outbox/outbox.json"
	ob2.stats_path = "user://test_outbox/stats.json"
	ob2.load_outbox()
	_check(ob2.size() == 2, "持久化读回 2 条", str(ob2.size()))
	_check(str(ob2.events()[0].get("event_id", "")) == "p0", "读回事件顺序一致")

	# TTL 过期清理
	var ob3 := AnalyticsOutbox.new()
	ob3.prefix = "user://test_outbox"
	ob3.outbox_path = "user://test_outbox/outbox.json"
	ob3.stats_path = "user://test_outbox/stats.json"
	ob3.max_size = 10
	ob3.ttl_ms = 86400000
	ob3.wipe()
	ob3.load_outbox()
	ob3.push({"event_id": "old", "event_name": "t", "occurred_at_ms": now - 90000000})
	ob3.push({"event_id": "fresh", "event_name": "t", "occurred_at_ms": now})
	_check(ob3.size() == 2, "过期清理后剩 track_dropped + 新事件", str(ob3.size()))
	var has_fresh := false
	for e in ob3.events():
		if str(e.get("event_id", "")) == "fresh":
			has_fresh = true
	_check(has_fresh, "保留新事件")
	_check(ob3.dropped_total >= 1, "过期至少丢 1 条", str(ob3.dropped_total))

	_check(FileAccess.file_exists("user://test_outbox/stats.json"), "stats.json 已落盘")
	ob.wipe()
	ob2.wipe()
	ob3.wipe()
