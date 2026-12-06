extends Node
## 埋点上报器：从 outbox 取批量 POST 到 endpoint；失败指数退避重试，耗尽则丢弃并记 track_dropped。
## 仅在 endpoint 非空且玩家同意（set_active(true)）后激活；HTTP 全异步，不阻塞主流程。
## 对齐《埋点与迭代机制》§0.2：批量 / 本地缓存 / 失败重试 / 丢失率监控。

signal batch_settled(ok: bool, count: int)

var outbox = null  # AnalyticsOutbox
var endpoint_url := ""
var batch_size := 20
var retry_max := 3
var retry_base_ms := 1000
var timeout_sec := 10
var enabled := false

var _flush_interval := 30.0
var _timer: Timer = null
var _inflight: HTTPRequest = null
var _attempts := 0
var _current_batch: Array = []
var _retry_scheduled := false


func configure(cfg: Dictionary, ob) -> void:
	endpoint_url = str(cfg.get("endpoint_url", ""))
	batch_size = int(cfg.get("batch_size", 20))
	retry_max = int(cfg.get("retry_max", 3))
	retry_base_ms = int(cfg.get("retry_base_ms", 1000))
	timeout_sec = int(cfg.get("request_timeout_sec", 10))
	_flush_interval = float(int(cfg.get("flush_interval_sec", 30)))
	outbox = ob


func _ready() -> void:
	_timer = Timer.new()
	_timer.one_shot = false
	_timer.wait_time = _flush_interval
	_timer.timeout.connect(_on_tick)
	add_child(_timer)
	if endpoint_url != "":
		_timer.start()


func set_active(v: bool) -> void:
	enabled = v
	if enabled:
		# 激活时立即尝试发送一次，排空历史积压。
		_on_tick()


func flush_now() -> void:
	if enabled and endpoint_url != "" and _inflight == null and not _retry_scheduled:
		_try_send()


func _on_tick() -> void:
	if not enabled or endpoint_url == "":
		return
	if _inflight != null or _retry_scheduled:
		return
	_try_send()


func _try_send() -> void:
	if not is_inside_tree():
		# 刚装配尚未进树（如 Game._ready 当帧），下一帧再试，避免 request/get_tree 拿到 null。
		call_deferred("_try_send")
		return
	if outbox == null:
		return
	var pending: int = outbox.size()
	if pending <= 0:
		return
	_current_batch = outbox.peek_batch(batch_size)
	if _current_batch.is_empty():
		return
	_attempts = 0
	_send_once()


func _send_once() -> void:
	if _inflight != null:
		_inflight.queue_free()
		_inflight = null
	_inflight = HTTPRequest.new()
	_inflight.timeout = timeout_sec
	add_child(_inflight)
	_inflight.request_completed.connect(_on_response)
	var body: String = JSON.stringify({"events": _current_batch})
	var err: int = _inflight.request(endpoint_url, PackedStringArray(["Content-Type: application/json"]), HTTPClient.METHOD_POST, body)
	if err != OK:
		_handle_failure("REQUEST_ERROR")


func _on_response(result: int, response_code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	if _inflight != null:
		_inflight.queue_free()
		_inflight = null
	var ok: bool = (result == HTTPRequest.RESULT_SUCCESS and response_code >= 200 and response_code < 300)
	if ok:
		var n: int = _current_batch.size()
		outbox.ack(n)
		_current_batch = []
		batch_settled.emit(true, n)
		# 还有剩余则连续发送下一批。
		_try_send()
	else:
		_handle_failure("HTTP_%d" % response_code)


func _handle_failure(reason: String) -> void:
	_attempts += 1
	if _attempts <= retry_max:
		var tree := get_tree()
		if tree == null:
			call_deferred("_try_send")
			return
		var delay: float = float(retry_base_ms) * pow(2.0, float(_attempts - 1)) / 1000.0
		_retry_scheduled = true
		await tree.create_timer(delay).timeout
		_retry_scheduled = false
		if not is_inside_tree():
			return
		_send_once()
	else:
		var n: int = _current_batch.size()
		outbox.drop(n, "UPLOAD_FAILED:%s" % reason)
		_current_batch = []
		batch_settled.emit(false, n)
		# 丢弃后继续尝试后续批次（可能是瞬时故障）。
		_try_send()
