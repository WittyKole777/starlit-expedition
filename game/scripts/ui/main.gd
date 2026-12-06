extends Control
## 界面：挂机 / 改装 / 星图 / 事件 四页 + 离线结算弹窗。
## 只读 Game 的 ViewModel 并调用其用例方法。

const QUALITY_COLOR := {
	"WHITE": Color(0.86, 0.87, 0.90), "GREEN": Color(0.45, 0.85, 0.50),
	"BLUE": Color(0.40, 0.68, 0.98), "PURPLE": Color(0.72, 0.50, 0.96),
	"ORANGE": Color(0.98, 0.65, 0.25), "RED": Color(0.95, 0.32, 0.32)
}
const RES_NAMES := {"alloy": "合金", "energy": "能源", "data": "数据"}

var _hud: Label
var _rate: Label
var _status: Label
var _tab: TabContainer
var _idle_box: VBoxContainer
var _loadout_box: VBoxContainer
var _map_box: VBoxContainer
var _event_box: VBoxContainer
var _log_box: RichTextLabel
var _popup: Control
var _popup_text: Label
var _consent_popup: Control


func _ready() -> void:
	_apply_theme()
	_build_ui()
	Game.changed.connect(_on_changed)
	Game.logged.connect(_on_log)
	_refresh_all()
	if Game.privacy_needs_prompt():
		_consent_popup.visible = true
	elif not Game.pending().is_empty():
		_show_offline_popup()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("tab="):
			_tab.current_tab = clampi(int(arg.substr(4)), 0, 3)
			_popup.visible = false
			_refresh_lists()


func _apply_theme() -> void:
	var t := Theme.new()
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["PingFang SC", "Heiti SC", "Noto Sans CJK SC", "Microsoft YaHei", "sans-serif"])
	t.default_font = f
	t.default_font_size = 16
	theme = t


func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color(0.055, 0.065, 0.09)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 10)
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	margin.add_child(root)

	var title := Label.new()
	title.text = "星渊远征 · MVP"
	title.add_theme_font_size_override("font_size", 22)
	title.add_theme_color_override("font_color", Color(0.65, 0.82, 1.0))
	root.add_child(title)

	_hud = Label.new()
	_hud.add_theme_font_size_override("font_size", 17)
	root.add_child(_hud)

	_tab = TabContainer.new()
	_tab.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(_tab)

	_idle_box = _make_tab("挂机")
	_loadout_box = _make_tab("改装")
	_map_box = _make_tab("星图")
	_event_box = _make_tab("事件")
	# 放在所有页签创建之后连接，避免首个页签加入时回调到尚未赋值的容器。
	_tab.tab_changed.connect(func(_i): _refresh_lists())

	_log_box = RichTextLabel.new()
	_log_box.custom_minimum_size = Vector2(0, 120)
	_log_box.scroll_following = true
	_log_box.bbcode_enabled = false
	root.add_child(_log_box)

	_build_popup()
	_build_consent_popup()


func _make_tab(tab_title: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = tab_title
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_tab.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)
	scroll.add_child(box)
	return box


func _build_popup() -> void:
	_popup = Control.new()
	_popup.visible = false
	_popup.set_anchors_preset(Control.PRESET_FULL_RECT)
	_popup.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_popup)

	var dim := ColorRect.new()
	dim.color = Color(0.0, 0.0, 0.0, 0.62)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_popup.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_popup.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(620, 0)
	center.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 26)
	margin.add_theme_constant_override("margin_right", 26)
	margin.add_theme_constant_override("margin_top", 20)
	margin.add_theme_constant_override("margin_bottom", 20)
	panel.add_child(margin)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	margin.add_child(box)
	var t := Label.new()
	t.text = "离线收益结算"
	t.add_theme_font_size_override("font_size", 21)
	t.add_theme_color_override("font_color", Color(0.65, 0.85, 1.0))
	box.add_child(t)
	_popup_text = Label.new()
	_popup_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_popup_text.custom_minimum_size = Vector2(560, 0)
	box.add_child(_popup_text)
	var btn := Button.new()
	btn.text = "领取并继续"
	btn.custom_minimum_size = Vector2(0, 42)
	btn.pressed.connect(_on_claim)
	box.add_child(btn)


func _build_consent_popup() -> void:
	# 首次启动隐私同意弹窗：独立于离线弹窗，优先展示。
	_consent_popup = Control.new()
	_consent_popup.visible = false
	_consent_popup.set_anchors_preset(Control.PRESET_FULL_RECT)
	_consent_popup.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_consent_popup)

	var dim := ColorRect.new()
	dim.color = Color(0.0, 0.0, 0.0, 0.74)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_consent_popup.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_consent_popup.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(640, 0)
	center.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 28)
	margin.add_theme_constant_override("margin_right", 28)
	margin.add_theme_constant_override("margin_top", 22)
	margin.add_theme_constant_override("margin_bottom", 22)
	panel.add_child(margin)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	margin.add_child(box)

	var t := Label.new()
	t.text = "隐私与数据收集"
	t.add_theme_font_size_override("font_size", 21)
	t.add_theme_color_override("font_color", Color(0.65, 0.85, 1.0))
	box.add_child(t)

	var body := Label.new()
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.custom_minimum_size = Vector2(580, 0)
	body.text = "为持续改进《星渊远征》，我们会在本机记录匿名使用数据（如启动、离线结算、装备与战斗操作）。\n\n· 数据仅保存在你的设备上，不上传、不联网、不包含任何个人身份信息。\n· 你可以随时在「调试」中关闭；关闭后不会记录任何数据。\n· 不同意也完全不影响游戏体验。\n\n是否同意记录本地匿名埋点？"
	box.add_child(body)

	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 10)
	btns.alignment = BoxContainer.ALIGNMENT_END
	var deny := Button.new()
	deny.text = "不同意，仅游玩"
	deny.custom_minimum_size = Vector2(0, 40)
	deny.pressed.connect(_on_privacy_consent.bind(false))
	btns.add_child(deny)
	var allow := Button.new()
	allow.text = "同意并继续"
	allow.custom_minimum_size = Vector2(0, 40)
	allow.pressed.connect(_on_privacy_consent.bind(true))
	btns.add_child(allow)
	box.add_child(btns)


# ---------- 刷新 ----------

func _on_changed() -> void:
	_refresh_hud()
	_refresh_lists()


func _refresh_all() -> void:
	_refresh_hud()
	_refresh_lists()


func _refresh_hud() -> void:
	var d: Dictionary = Game.derived()
	var zp: Dictionary = Game.state["zone_progress"]
	_hud.text = "%s   |   CP %d   功耗 %d/%d   |   %s / %s" % [
		Game.format_resources(), int(d["cp_int"]), int(d["total_power"]), int(d["reactor_output"]),
		str(zp["current_zone"]), str(zp["current_node"])
	]


func _refresh_lists() -> void:
	if _idle_box == null:
		return
	match _tab.current_tab:
		0:
			_rebuild_idle()
		1:
			_rebuild_loadout()
		2:
			_rebuild_map()
		3:
			_rebuild_event()


func _clear(node: Node) -> void:
	for c in node.get_children():
		node.remove_child(c)
		c.queue_free()


func _label(text: String, size: int = 16, color: Color = Color(0.88, 0.90, 0.94)) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _button(text: String, cb: Callable, disabled: bool = false) -> Button:
	var b := Button.new()
	b.text = text
	b.disabled = disabled
	b.custom_minimum_size = Vector2(0, 32)
	b.pressed.connect(cb)
	return b


func _reason_text(reason: String) -> String:
	match reason:
		"OVER_POWER": return "电力超限"
		"SLOT_TYPE_MISMATCH": return "槽位类型不匹配"
		"SLOT_LOCKED": return "槽位未解锁"
		"MODULE_ALREADY_EQUIPPED": return "模块已装备在其他槽"
		"INSUFFICIENT_RESOURCES": return "资源不足"
		"MAX_LEVEL": return "已满级"
		"INSUFFICIENT_ENERGY": return "能源不足"
		"PREV_NOT_CLEARED": return "前置节点未通关"
		"ALREADY_SCANNED": return "已扫描"
		"PREREQUISITE_NOT_MET": return "前置条件未满足"
		"NODE_LOCKED": return "节点未发现"
		"BOSS_NOT_SCANNED": return "Boss 未扫描"
		_:
			return reason


func _rebuild_idle() -> void:
	_clear(_idle_box)
	var zid := str(Game.state["zone_progress"]["current_zone"])
	var nid := str(Game.state["zone_progress"]["current_node"])
	var z: Dictionary = Game.cfg.zone_of(zid)
	var node: Dictionary = Game.cfg.node_of(zid, nid)
	var d: Dictionary = Game.derived()
	var rates: Dictionary = Game.rates("ONLINE")

	_idle_box.add_child(_label("%s · %s" % [str(z.get("name", zid)), str(node.get("name", nid))], 19, Color(0.70, 0.86, 1.0)))
	_idle_box.add_child(_label("战力 %d / 推荐 %d   敌人强度 %d" % [int(d["cp_int"]), int(node.get("recommended_cp", 0)), int(node.get("enemy_strength", 0))]))
	var line: String = "在线产出：合金 %.2f / 分   能源 %.2f / 分   数据 %.2f / 分" % [float(rates["alloy"]), float(rates["energy"]), float(rates["data"])]
	_idle_box.add_child(_label(line))
	var off: String = "离线效率 %d%% · 单次上限 %d 小时" % [int(z.get("offline_efficiency_bp", 6500)) / 100, int(z.get("offline_cap_hours", 12))]
	_idle_box.add_child(_label(off, 15, Color(0.65, 0.72, 0.80)))

	if not bool(d["can_produce"]):
		_idle_box.add_child(_label("⚠ 停止挂机：%s" % _reason_text(str(d["stop_reason"])), 16, Color(0.98, 0.55, 0.45)))
	else:
		_idle_box.add_child(_label("挂机中：自动战斗与采集运行正常。", 15, Color(0.55, 0.85, 0.62)))

	# 下一个可扫描节点
	var next_scan := ""
	for n in Game.nodes_view():
		if not bool(n["scanned"]) and not bool(n["cleared"]):
			next_scan = str(n["node_id"])
			break
	if next_scan != "":
		var nn: Dictionary = Game.cfg.node_of(zid, next_scan)
		_idle_box.add_child(_button("扫描节点 %s（能源 %d）" % [str(nn.get("name", next_scan)), int(nn.get("scan_energy_cost", 0))], _on_scan.bind(next_scan)))

	# 节点列表
	_idle_box.add_child(_label("— 本区节点 —", 15, Color(0.62, 0.70, 0.80)))
	for n in Game.nodes_view():
		var state_txt := "已通关" if bool(n["cleared"]) else ("已发现" if bool(n["scanned"]) else "未发现")
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 8)
		var txt: String = "%s %s  CP %d  [%s]" % [str(n["name"]), "(Boss)" if bool(n["is_boss"]) else "", int(n["recommended_cp"]), state_txt]
		var l := _label(txt, 15)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hb.add_child(l)
		if bool(n["scanned"]) and not bool(n["current"]):
			hb.add_child(_button("前往", _on_select_node.bind(str(n["node_id"]))))
		_idle_box.add_child(hb)

	# Boss 与解锁
	var boss := {}
	for n in Game.nodes_view():
		if bool(n["is_boss"]):
			boss = n
	if not boss.is_empty() and bool(boss["scanned"]) and not bool(boss["cleared"]):
		var boss_id := str(Game.cfg.node_of(zid, str(boss["node_id"])).get("boss_id", ""))
		var bpv: Dictionary = Game.prod.boss_preview(Game.state, boss_id)
		_idle_box.add_child(_button("挑战 Boss：%s（有效 CP %d / 胜率 %d%%）" % [str(boss["name"]), int(bpv["cp_int"]), int(float(bpv["chance"]) * 100.0)], _on_boss))
		for note in bpv["notes"]:
			_idle_box.add_child(_label("   · " + str(note), 13, Color(0.85, 0.72, 0.45)))
	var nz: String = Game.next_zone()
	if nz != "":
		var cur_boss_cleared := false
		for n in Game.nodes_view():
			if bool(n["is_boss"]) and bool(n["cleared"]):
				cur_boss_cleared = true
		if cur_boss_cleared:
			var zc: Dictionary = Game.cfg.zone_of(nz)
			_idle_box.add_child(_button("解锁下一星区：%s（数据 %d / 能源 %d）" % [str(zc.get("name", nz)), int(zc["unlock_costs"]["data"]), int(zc["unlock_costs"]["energy"])], _on_unlock_zone.bind(nz)))

	# 反应堆
	_idle_box.add_child(_label("— 反应堆 —", 15, Color(0.62, 0.70, 0.80)))
	var rl := int(Game.state["reactor_level"])
	var cost := {}
	if rl < 5:
		cost = Game.loadout.REACTOR_COSTS[rl + 1]
	_idle_box.add_child(_button("升级反应堆 Lv%d → Lv%d（合金 %d / 数据 %d）" % [rl, rl + 1, int(cost.get("alloy", 0)), int(cost.get("data", 0))], _on_reactor, rl >= 5))

	if OS.is_debug_build():
		_idle_box.add_child(HSeparator.new())
		_idle_box.add_child(_label("— 调试（仅 Debug 构建可见）—", 14, Color(0.55, 0.55, 0.62)))
		var dbg := HBoxContainer.new()
		dbg.add_theme_constant_override("separation", 6)
		dbg.add_child(_button("+5万合金/+2万能源/+5千数据", func(): Game.debug_grant(50000, 20000, 5000); _refresh_all()))
		dbg.add_child(_button("重置存档", func(): Game.reset_game(); _refresh_all()))
		_idle_box.add_child(dbg)
		var privacy := CheckBox.new()
		privacy.text = "本地埋点（隐私同意后记录，仅存本机）"
		privacy.button_pressed = bool(Game.state.get("settings", {}).get("privacy_consent", false))
		privacy.toggled.connect(func(on: bool): Game.set_analytics_consent(on); _refresh_all())
		_idle_box.add_child(privacy)


func _rebuild_loadout() -> void:
	_clear(_loadout_box)
	var d: Dictionary = Game.derived()
	var bar := ProgressBar.new()
	bar.max_value = float(d["reactor_output"])
	bar.value = float(d["total_power"])
	bar.custom_minimum_size = Vector2(0, 18)
	_loadout_box.add_child(bar)
	_loadout_box.add_child(_label("电力 %d / %d   CP %d   %s" % [int(d["total_power"]), int(d["reactor_output"]), int(d["cp_int"]), "可挂机" if bool(d["can_produce"]) else "停止挂机"]))

	_loadout_box.add_child(_label("— 槽位 —", 15, Color(0.62, 0.70, 0.80)))
	for s in Game.slots_view():
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 8)
		var txt: String = ""
		if bool(s["unlocked"]):
			if s["instance"].is_empty():
				txt = "%s [%s]  空置" % [str(s["slot_id"]), str(s["slot_type"])]
			else:
				var inst: Dictionary = s["instance"]
				var m: Dictionary = s["module"]
				txt = "%s  %s %s Lv%d  功耗 %d" % [str(s["slot_id"]), str(m.get("name", "")), str(inst["quality"]), int(inst["level"]), int(s["power"])]
		else:
			txt = "%s [%s]  未解锁（数据 %d，通关 %s）" % [str(s["slot_id"]), str(s["slot_type"]), int(s["unlock_data"]), str(s["unlock_node"])]
		var l := _label(txt, 15, QUALITY_COLOR.get(str(s["instance"].get("quality", "WHITE")), Color(0.88, 0.90, 0.94)))
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hb.add_child(l)
		if bool(s["unlocked"]) and not s["instance"].is_empty():
			hb.add_child(_button("卸下", _on_unequip.bind(str(s["slot_id"]))))
		elif not bool(s["unlocked"]):
			hb.add_child(_button("解锁", _on_unlock_slot.bind(str(s["slot_id"]))))
		_loadout_box.add_child(hb)

	_loadout_box.add_child(_label("— 背包 —", 15, Color(0.62, 0.70, 0.80)))
	for it in Game.inventory_view():
		var card := VBoxContainer.new()
		card.add_theme_constant_override("separation", 2)
		var q := str(it["quality"])
		card.add_child(_label("%s  %s Lv%d  功耗 %d  %s" % [str(it["name"]), q, int(it["level"]), int(it["power"]), "已装备" if bool(it["equipped"]) else ""], 16, QUALITY_COLOR.get(q, Color.WHITE)))
		if not it["affixes"].is_empty():
			card.add_child(_label("    " + " / ".join(it["affixes"]), 13, Color(0.62, 0.72, 0.82)))
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 6)
		var c: Dictionary = it["upgrade_cost"]
		hb.add_child(_button("升级 Lv%d（合金 %d/能源 %d/数据 %d）" % [int(it["level"]) + 1, int(c["alloy"]), int(c["energy"]), int(c["data"])], _on_upgrade.bind(str(it["instance_id"]))))
		if not bool(it["equipped"]):
			hb.add_child(_button("装备", _on_equip.bind(str(it["instance_id"]))))
		card.add_child(hb)
		_loadout_box.add_child(card)
		_loadout_box.add_child(HSeparator.new())


func _rebuild_map() -> void:
	_clear(_map_box)
	_map_box.add_child(_label("星图（线性推进，Boss 首通后支付成本解锁下一区）", 15, Color(0.65, 0.75, 0.86)))
	for z in Game.zones_view():
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 8)
		var st: String = "当前" if bool(z["current"]) else ("已解锁" if bool(z["unlocked"]) else "未解锁")
		var txt: String = "%s %s  推荐 CP %d  [%s]" % [str(z["zone_id"]), str(z["name"]), int(z["recommended_cp"]), st]
		var l := _label(txt, 16, Color(0.75, 0.88, 1.0) if bool(z["current"]) else Color(0.88, 0.90, 0.94))
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hb.add_child(l)
		if not bool(z["unlocked"]):
			hb.add_child(_button("解锁", _on_unlock_zone.bind(str(z["zone_id"]))))
		_map_box.add_child(hb)
	_map_box.add_child(HSeparator.new())
	_map_box.add_child(_label("当前星区节点", 15, Color(0.62, 0.70, 0.80)))
	for n in Game.nodes_view():
		var st := "已通关" if bool(n["cleared"]) else ("已发现" if bool(n["scanned"]) else "未发现")
		_map_box.add_child(_label("%s %s（CP %d / 敌强 %d）%s" % [str(n["node_id"]), str(n["name"]), int(n["recommended_cp"]), int(n["enemy_strength"]), st], 15))


func _rebuild_event() -> void:
	_clear(_event_box)
	var ev: Dictionary = Game.active_event()
	if ev.is_empty():
		_event_box.add_child(_label("暂无待处理事件。继续挂机，下次上线会获得保底事件。", 16, Color(0.72, 0.78, 0.86)))
		return
	var conf: Dictionary = ev["config"]
	_event_box.add_child(_label(str(conf.get("name", "深空信号")), 20, Color(0.98, 0.80, 0.45)))
	_event_box.add_child(_label(str(conf.get("desc", "")), 15, Color(0.80, 0.84, 0.90)))
	var cp := int(Game.derived()["cp_int"])
	_event_box.add_child(_label("我方战力 %d" % cp, 14, Color(0.62, 0.72, 0.82)))
	for o in conf.get("options", []):
		var action := str(o.get("action_type", "BYPASS"))
		var hint := ""
		if action == "BATTLE":
			hint = "（自动战斗）"
		elif action == "LANDER":
			hint = "（成功率 %d%%）" % int(int(o.get("success_rate_bp", 0)) / 100)
		_event_box.add_child(_button("%s %s" % [str(o.get("label", o["option_id"])), hint], _on_event_option.bind(str(o["option_id"]))))


# ---------- 回调 ----------

func _on_scan(node_id: String) -> void:
	var r: Dictionary = Game.scan(node_id)
	if not bool(r.get("ok", false)):
		_on_log("扫描失败：" + _reason_text(str(r.get("reason", ""))))
	_refresh_all()


func _on_select_node(node_id: String) -> void:
	Game.select_node(node_id)
	_refresh_all()


func _on_boss() -> void:
	var r: Dictionary = Game.challenge_boss()
	if bool(r.get("ok", false)):
		var notes: Array = r.get("notes", [])
		var suffix := ("  生效：" + "；".join(notes)) if not notes.is_empty() else ""
		if bool(r["win"]):
			_on_log("Boss 战胜利！" + (" 首通奖励已入库。" if bool(r.get("first_clear", false)) else "") + suffix)
		else:
			_on_log("Boss 战失败，Build 无损，可调整后重试。" + suffix)
	_refresh_all()


func _on_unlock_zone(zone_id: String) -> void:
	var r: Dictionary = Game.unlock_zone(zone_id)
	if not bool(r.get("ok", false)):
		_on_log("解锁失败：" + _reason_text(str(r.get("reason", ""))))
	_refresh_all()


func _on_reactor() -> void:
	var r: Dictionary = Game.reactor_upgrade()
	if not bool(r.get("ok", false)):
		_on_log("反应堆升级失败：" + _reason_text(str(r.get("reasons", ["?"])[0] if r.has("reasons") else "")))
	_refresh_all()


func _on_unlock_slot(slot_id: String) -> void:
	var r: Dictionary = Game.unlock_slot(slot_id)
	if not bool(r.get("ok", false)):
		_on_log("槽位解锁失败：" + _reason_text(str(r.get("reasons", ["?"])[0] if r.has("reasons") else "")))
	_refresh_all()


func _on_equip(iid: String) -> void:
	var slots: Array = Game.slots_view()
	var target := ""
	var inst := {}
	for it in Game.inventory_view():
		if str(it["instance_id"]) == iid:
			inst = it
	if inst.is_empty():
		return
	for s in slots:
		if not bool(s["unlocked"]):
			continue
		if str(s["slot_type"]) == str(inst["slot_type"]) and s["instance"].is_empty():
			target = str(s["slot_id"])
			break
	if target == "":
		for s in slots:
			if bool(s["unlocked"]) and str(s["slot_type"]) == str(inst["slot_type"]):
				target = str(s["slot_id"])
				break
	if target == "":
		_on_log("没有可用槽位。")
		return
	var r: Dictionary = Game.equip(iid, target)
	if not bool(r.get("ok", false)):
		_on_log("装备失败：" + ", ".join(r.get("reasons", [])))
	_refresh_all()


func _on_unequip(slot_id: String) -> void:
	Game.unequip(slot_id)
	_refresh_all()


func _on_upgrade(iid: String) -> void:
	var r: Dictionary = Game.upgrade(iid)
	if not bool(r.get("ok", false)):
		_on_log("升级失败：" + _reason_text(str(r.get("reasons", ["?"])[0] if r.has("reasons") else "")))
	_refresh_all()


func _on_event_option(option_id: String) -> void:
	var r: Dictionary = Game.resolve_event(option_id)
	if bool(r.get("ok", false)):
		_on_log(("成功" if bool(r["success"]) else "失败") + "：" + str(r.get("text", "")))
	else:
		_on_log("事件处理失败：" + _reason_text(str(r.get("reason", ""))))
	_tab.current_tab = 3
	_refresh_all()


func _on_claim() -> void:
	var p: Dictionary = Game.pending()
	if p.is_empty():
		_popup.visible = false
		return
	var r: Dictionary = Game.claim_offline(str(p["settlement_id"]))
	if bool(r.get("ok", false)):
		_popup.visible = false
		_refresh_all()


func _show_offline_popup() -> void:
	var p: Dictionary = Game.pending()
	if p.is_empty():
		return
	var d: Dictionary = p["resource_delta"]
	var zid := str(p.get("zone_id", "Z1"))
	var eff := int(Game.cfg.zone_of(zid).get("offline_efficiency_bp", 6500)) / 100
	var actual_min := int(p["elapsed_ms"]) / 60000
	var counted_min := int(p["capped_ms"]) / 60000
	var capped := int(p["elapsed_ms"]) > int(p["capped_ms"])
	_popup_text.text = "挂机位置：%s / %s\n实际离线 %d 分钟，计入 %d 分钟（效率 %d%%）%s\n\n合金 +%s   能源 +%s   数据 +%s\n\n离线不产出星尘、不触发事件。" % [
		zid, str(p.get("node_id", "")), actual_min, counted_min, eff,
		"\n⚠ 超出 12 小时上限的部分未累计" if capped else "",
		Game._num(int(d["alloy"])), Game._num(int(d["energy"])), Game._num(int(d["data"]))
	]
	_popup.visible = true


func _on_privacy_consent(granted: bool) -> void:
	Game.resolve_privacy_consent(granted)
	_consent_popup.visible = false
	if not Game.pending().is_empty():
		_show_offline_popup()
	_refresh_all()


func _on_log(text: String) -> void:
	if _log_box == null:
		return
	_log_box.append_text("· " + text + "\n")
