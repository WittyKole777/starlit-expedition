extends RefCounted
## 待上报事件的本地持久化队列（outbox）。
## 契约对齐《埋点与迭代机制》§0.2：上限 outbox_max 条、保留 ttl_ms，超限丢最旧并记 track_dropped。
## track_dropped 事件优先保留：腾位时先丢普通数据事件，确保丢失原因能被上报统计。
## 纯逻辑 + 磁盘读写，可在无头测试中直接实例化，不依赖场景树。

var prefix := "user://analytics"
var outbox_path := "user://analytics/outbox.json"
var stats_path := "user://analytics/stats.json"
var max_size := 500
var ttl_ms := 86400000

var dropped_total := 0
var sent_total := 0
var last_error := ""

var _events: Array = []


func _init() -> void:
	load_outbox()


func load_outbox() -> void:
	_events = []
	if not FileAccess.file_exists(outbox_path):
		return
	var txt := FileAccess.get_file_as_string(outbox_path)
	if txt == "":
		return
	var parsed = JSON.parse_string(txt)
	if typeof(parsed) == TYPE_DICTIONARY and parsed.has("events"):
		_events = parsed["events"]
	elif typeof(parsed) == TYPE_ARRAY:
		_events = parsed
	_sweep_expired()


func save() -> void:
	var dir_ok := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(prefix))
	if dir_ok != OK:
		last_error = "OUTBOX_MKDIR_FAILED"
		return
	var f := FileAccess.open(outbox_path, FileAccess.WRITE)
	if f == null:
		last_error = "OUTBOX_OPEN_FAILED"
		return
	f.store_string(JSON.stringify({"events": _events}))
	f.close()
	save_stats()


func size() -> int:
	return _events.size()


func events() -> Array:
	return _events


func push(ev: Dictionary) -> void:
	_sweep_expired()
	_events.append(ev)
	_enforce_cap()


func push_many(evs: Array) -> void:
	_sweep_expired()
	for e in evs:
		_events.append(e)
	_enforce_cap()


func peek_batch(n: int) -> Array:
	var out: Array = []
	var m: int = mini(n, _events.size())
	for i in range(m):
		out.append(_events[i])
	return out


func ack(n: int) -> void:
	## 上报成功：移除前 n 条并累计 sent。
	var k: int = mini(n, _events.size())
	for i in range(k):
		_events.pop_front()
	sent_total += k
	save()


func drop(n: int, reason: String) -> void:
	## 上报失败且重试耗尽：丢弃前 n 条并记 track_dropped。
	var k: int = mini(n, _events.size())
	for i in range(k):
		_events.pop_front()
	dropped_total += k
	_emit_track_dropped(k, reason)
	save()


func save_stats() -> void:
	var total := sent_total + dropped_total
	var loss: float = (float(dropped_total) / float(total)) if total > 0 else 0.0
	var stats: Dictionary = {
		"sent_total": sent_total,
		"dropped_total": dropped_total,
		"loss_rate": loss,
		"outbox_size": _events.size(),
		"updated_at_ms": int(Time.get_unix_time_from_system() * 1000.0)
	}
	var f := FileAccess.open(stats_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(stats))
		f.close()


func wipe() -> void:
	_events = []
	dropped_total = 0
	sent_total = 0
	for p in [outbox_path, stats_path]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))


func _enforce_cap() -> void:
	var evicted := 0
	while _events.size() > max_size:
		_evict_one()
		evicted += 1
	if evicted > 0:
		dropped_total += evicted
		_emit_track_dropped(evicted, "OUTBOX_OVERFLOW")
		save()


func _sweep_expired() -> void:
	if ttl_ms <= 0:
		return
	var now := int(Time.get_unix_time_from_system() * 1000.0)
	var kept: Array = []
	var evicted := 0
	for e in _events:
		var ts: int = int(e.get("occurred_at_ms", 0))
		if ts > 0 and now - ts > ttl_ms:
			evicted += 1
		else:
			kept.append(e)
	if evicted > 0:
		_events = kept
		dropped_total += evicted
		_emit_track_dropped(evicted, "OUTBOX_EXPIRED")
		save()


func _evict_one() -> void:
	## 丢一条：优先丢最旧的非 track_dropped，保证丢失原因事件能被上报。
	var idx := -1
	for i in range(_events.size()):
		if str(_events[i].get("event_name", "")) != "track_dropped":
			idx = i
			break
	if idx == -1:
		idx = 0
	_events.pop_at(idx)


func _emit_track_dropped(count: int, reason: String) -> void:
	## 生成一条 track_dropped 并入队；若队列已满，先腾一个位置（可能再多丢 1 条数据）。
	if _events.size() >= max_size and _events.size() > 0:
		_evict_one()
		dropped_total += 1
	var now_ms := int(Time.get_unix_time_from_system() * 1000.0)
	var e: Dictionary = {
		"event_id": "drop_%d_%06d" % [now_ms, int(Time.get_ticks_msec()) % 1000000],
		"event_name": "track_dropped",
		"event_version": 1,
		"occurred_at_ms": now_ms,
		"dropped_count": count,
		"reason": reason
	}
	_events.append(e)
