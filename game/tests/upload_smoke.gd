extends SceneTree
## 埋点上报通道冒烟测试。
## 成功模式：事件应送达本地收集器并被 outbox ack（sent 累计、队列清空）。
## 失败模式：指向无人监听端口，重试耗尽后丢弃并记 track_dropped（dropped 累计）。
## 用法：godot --headless --path . --script res://tests/upload_smoke.gd -- endpoint=http://127.0.0.1:PORT mode=success|fail count=N

const Analytics := preload("res://scripts/core/analytics.gd")
const Outbox := preload("res://scripts/core/analytics_outbox.gd")
const Uploader := preload("res://scripts/core/analytics_uploader.gd")

func _initialize() -> void:
	var endpoint := ""
	var mode := "success"
	var count := 5
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("endpoint="):
			endpoint = arg.substr(9)
		elif arg.begins_with("mode="):
			mode = arg.substr(5)
		elif arg.begins_with("count="):
			count = int(arg.substr(6))
	if mode == "fail" and endpoint == "":
		endpoint = "http://127.0.0.1:1"  # 无人监听 → 连接失败

	var cfg: Dictionary = {
		"endpoint_url": endpoint,
		"batch_size": 5,
		"flush_interval_sec": 30,
		"outbox_max": 500,
		"outbox_ttl_ms": 86400000,
		"retry_max": 3,
		"retry_base_ms": 80,
		"request_timeout_sec": 3
	}

	var a := Analytics.new()
	a.prefix = "user://test_smoke"
	a.config = cfg
	a.upload_enabled = true
	a.set_consent(true)

	var ob := Outbox.new()
	ob.prefix = "user://test_smoke"
	ob.outbox_path = "user://test_smoke/outbox.json"
	ob.stats_path = "user://test_smoke/stats.json"
	ob.max_size = 500
	ob.ttl_ms = 86400000
	ob.wipe()
	ob.load_outbox()
	a.attach_outbox(ob)

	var up := Uploader.new()
	up.configure(cfg, ob)
	root.add_child(up)
	await process_frame  # 等节点进入场景树后再发请求
	# 先入队事件，再激活上报器（激活时立即触发一次发送）。
	for i in range(count):
		a.track("smoke_event", {"i": i, "mode": mode})
	up.set_active(true)

	var start := Time.get_ticks_msec()
	var ok := false
	while Time.get_ticks_msec() - start < 8000:
		await process_frame
		if mode == "success":
			if ob.size() == 0 and ob.sent_total >= count:
				ok = true
				break
		else:
			if ob.dropped_total >= count:
				ok = true
				break

	print("SMOKE_RESULT mode=%s ok=%s sent=%d dropped=%d outbox=%d" % [mode, str(ok), ob.sent_total, ob.dropped_total, ob.size()])
	ob.wipe()
	quit(0 if ok else 1)
