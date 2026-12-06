extends RefCounted
## 本地 A/B 双槽存档。CRC/哈希只检测损坏，不做反作弊签名。

const PATH_A := "user://save_a.json"
const PATH_B := "user://save_b.json"
const PATH_HEAD := "user://save_head.json"
const SCHEMA_VERSION := 1

var last_error := ""
## 测试可改为 user://test_save，避免污染真实存档。
var prefix := "user://save"


func _pa() -> String:
	return prefix + "_a.json"


func _pb() -> String:
	return prefix + "_b.json"


func _ph() -> String:
	return prefix + "_head.json"


func _canonical(v: Variant) -> String:
	return JSON.stringify(v, "", true)


func checksum_of(payload: Dictionary) -> String:
	return _canonical(payload).sha256_text()


func _head() -> String:
	var f := FileAccess.open(_ph(), FileAccess.READ)
	if f == null:
		return "b"
	var d = JSON.parse_string(f.get_as_text())
	if typeof(d) != TYPE_DICTIONARY:
		return "b"
	return str(d.get("active", "b"))


func _write_head(active: String) -> void:
	var f := FileAccess.open(_ph(), FileAccess.WRITE)
	f.store_string(JSON.stringify({"active": active}, "", false))


func _read_slot(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	var env: Dictionary = parsed
	if int(env.get("schema_version", 0)) != SCHEMA_VERSION:
		return {}
	var payload = env.get("payload", null)
	if typeof(payload) != TYPE_DICTIONARY:
		return {}
	if str(env.get("checksum", "")) != checksum_of(payload):
		last_error = "CHECKSUM_MISMATCH"
		return {}
	return env


func load_best() -> Dictionary:
	var a := _read_slot(_pa())
	var b := _read_slot(_pb())
	var best: Dictionary = {}
	if not a.is_empty() and not b.is_empty():
		best = a if int(a.get("revision", 0)) >= int(b.get("revision", 0)) else b
	elif not a.is_empty():
		best = a
	elif not b.is_empty():
		best = b
	return best


func save(state: Dictionary) -> Dictionary:
	state["revision"] = int(state.get("revision", 0)) + 1
	var env := {
		"schema_version": SCHEMA_VERSION,
		"revision": int(state["revision"]),
		"saved_at_ms": int(Time.get_unix_time_from_system() * 1000.0),
		"checksum": checksum_of(state),
		"payload": state
	}
	var active := _head()
	var target := _pb() if active == "a" else _pa()
	var new_active := "b" if target == _pb() else "a"
	var text := JSON.stringify(env, "", false)
	var f := FileAccess.open(target, FileAccess.WRITE)
	if f == null:
		last_error = "WRITE_OPEN_FAILED"
		return {"ok": false, "error": last_error}
	f.store_string(text)
	f.flush()
	f.close()

	# 读回校验后才更新 head，失败保留旧档。
	var verify := _read_slot(target)
	if verify.is_empty() or int(verify.get("revision", -1)) != int(env["revision"]):
		last_error = "VERIFY_FAILED"
		return {"ok": false, "error": last_error}

	_write_head(new_active)
	return {"ok": true, "slot": new_active, "revision": int(env["revision"])}


func wipe() -> void:
	for p in [_pa(), _pb(), _ph()]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
