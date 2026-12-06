extends RefCounted
## 最小本地埋点：隐私同意后才记录；JSONL 落盘，不联网、不采集敏感信息。
## 事件名与《埋点与迭代机制》§1 对齐，MVP 只落地核心路径。

var consent := false
var prefix := "user://analytics"
var config: Dictionary = {}
var upload_enabled := false
var session_id := ""
var device_id_hash := "anon"
var _outbox = null  # AnalyticsOutbox，由 Game 装配
var ctx := {
	"app_version": "1.0.0",
	"config_version": "2026.12.05.1",
	"schema_version": 1,
	"platform": "UNKNOWN",
	"os_version": "",
	"device_model": "",
	"player_id": "",
	"install_days": 0,
	"ab_bucket": "control"
}

var _queue: Array = []
var _max_batch := 20
var last_error := ""


func _init() -> void:
	session_id = "s_%d" % int(Time.get_unix_time_from_system() * 1000.0)
	var uid := OS.get_unique_id()
	device_id_hash = uid.sha256_text().substr(0, 16) if uid != "" else "anon"
	ctx["platform"] = OS.get_name()
	ctx["os_version"] = OS.get_version()
	ctx["device_model"] = OS.get_model_name()
	config = _read_config()
	upload_enabled = str(config.get("endpoint_url", "")) != ""


func attach_outbox(ob) -> void:
	_outbox = ob


func _read_config() -> Dictionary:
	if not FileAccess.file_exists("res://data/analytics.json"):
		return {}
	var txt := FileAccess.get_file_as_string("res://data/analytics.json")
	var parsed = JSON.parse_string(txt)
	return parsed if typeof(parsed) == TYPE_DICTIONARY else {}


func set_consent(v: bool) -> void:
	consent = v
	if not v:
		_queue.clear()


func queued() -> int:
	return _queue.size()


func track(event_name: String, params: Dictionary = {}) -> bool:
	if not consent:
		return false
	var e := {
		"event_id": "%s_%06d" % [session_id, int(Time.get_ticks_msec())],
		"event_name": event_name,
		"event_version": 1,
		"occurred_at_ms": int(Time.get_unix_time_from_system() * 1000.0),
		"device_id_hash": device_id_hash,
		"session_id": session_id
	}
	for k in ctx.keys():
		e[k] = ctx[k]
	for k in params.keys():
		e[k] = params[k]
	if upload_enabled and _outbox != null:
		_outbox.push(e)
	_queue.append(e)
	if _queue.size() >= _max_batch:
		flush()
	return true


func flush() -> void:
	if not consent or _queue.is_empty():
		return
	var dir_ok := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(prefix))
	if dir_ok != OK:
		last_error = "MKDIR_FAILED"
		return
	var date := Time.get_date_string_from_system()
	var path := "%s/events-%s.jsonl" % [prefix, date]
	var f: FileAccess
	if FileAccess.file_exists(path):
		f = FileAccess.open(path, FileAccess.READ_WRITE)
		if f != null:
			f.seek_end()
	else:
		f = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		last_error = "OPEN_FAILED"
		return
	for e in _queue:
		f.store_line(JSON.stringify(e))
	f.flush()
	f.close()
	_queue.clear()


func wipe() -> void:
	if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(prefix)):
		var d := DirAccess.open(prefix)
		if d != null:
			for fn in d.get_files():
				d.remove(fn)
