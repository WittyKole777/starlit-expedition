extends SceneTree
## 生成“离线 8 小时”的演示存档，用于界面验收。
## 运行：godot --headless --path game --script res://tests/make_offline_save.gd

const ConfigDB := preload("res://scripts/core/config_db.gd")
const SaveSvc := preload("res://scripts/core/save.gd")
const StateFactory := preload("res://scripts/core/state_factory.gd")

func _initialize() -> void:
	var cfg = ConfigDB.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var s: Dictionary = StateFactory.new_state(cfg)
	StateFactory.install_starter_kit(cfg, s, rng)
	# 卸下采矿激光，展示“无采集”基准：15600 / 6240 / 1560
	for slot in s["slots"]:
		if str(slot["slot_id"]) == "slot_special_01":
			slot["module_instance_id"] = ""
	StateFactory.rebuild_index(s)
	s["resources"] = {"alloy": 0, "energy": 0, "data": 0, "stardust": 0}
	var hours := 8
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("hours="):
			hours = int(arg.substr(6))
		if arg == "boss=1":
			# 构造可挑战 Z1 Boss 的演示档：全槽解锁 + 武器 Lv6 + Boss 已扫描
			for slot in s["slots"]:
				slot["unlocked"] = true
			for inst in s["inventory"]:
				if str(inst["module_id"]).find("CANNON") >= 0 or str(inst["module_id"]).find("LASER") >= 0:
					inst["level"] = 6
			s["zone_progress"]["zones"]["Z1"]["scanned"].append("Z1N4")
			s["resources"] = {"alloy": 50000, "energy": 20000, "data": 5000, "stardust": 0}
			s["reactor_level"] = 3
			StateFactory.rebuild_index(s)
	var now := StateFactory.now_ms()
	s["created_at_ms"] = now - hours * 3600 * 1000 - 5000
	s["last_settled_at_ms"] = now - hours * 3600 * 1000
	var saver := SaveSvc.new()
	saver.wipe()
	var r: Dictionary = saver.save(s)
	print("demo save: ", r)
	quit(0)
