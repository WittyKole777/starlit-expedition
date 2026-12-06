#!/usr/bin/env bash
# 埋点上报通道冒烟：起本地 python 收集器，验证成功送达 + 失败丢弃两条路径。
# 仅在 RUN_UPLOAD_SMOKE=1 时由 ci.sh 调用（默认本地 ci 不跑，保持快速）。
set -euo pipefail
cd "$(dirname "$0")/.."
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
PY="${PYTHON:-python3}"
TMP="$(mktemp -d)"
SRV=""
cleanup() { [ -n "${SRV:-}" ] && kill "$SRV" 2>/dev/null || true; rm -rf "$TMP"; }
trap cleanup EXIT

# 取一个空闲端口
PORT="$("$PY" - <<'PY'
import socket
s = socket.socket()
s.bind(("127.0.0.1", 0))
print(s.getsockname()[1])
s.close()
PY
)"

# 启动收集服务器：把收到的 POST body 逐行写入文件
"$PY" - "$TMP/received.jsonl" "$PORT" <<'PY' &
import http.server, socketserver, sys
path, port = sys.argv[1], int(sys.argv[2])
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        body = self.rfile.read(n)
        with open(path, "ab") as f:
            f.write(body + b"\n")
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"ok")
    def log_message(self, *a):
        pass
socketserver.TCPServer.allow_reuse_address = True
with socketserver.TCPServer(("127.0.0.1", port), H) as httpd:
    httpd.serve_forever()
PY
SRV=$!
sleep 0.6

echo "== 1/2 上报成功（事件应送达并被 ack）=="
"$GODOT" --headless --path . --script res://tests/upload_smoke.gd -- endpoint="http://127.0.0.1:$PORT" mode=success count=5

echo "== 校验服务端实收事件 =="
"$PY" - "$TMP/received.jsonl" <<'PY'
import sys, json
n = 0
for line in open(sys.argv[1]):
    line = line.strip()
    if not line:
        continue
    obj = json.loads(line)
    n += sum(1 for e in obj.get("events", []) if e.get("event_name") == "smoke_event")
print("received_smoke_events=%d" % n)
sys.exit(0 if n >= 5 else 1)
PY

echo "== 2/2 上报失败（重试耗尽后丢弃并记 track_dropped）=="
"$GODOT" --headless --path . --script res://tests/upload_smoke.gd -- mode=fail count=5

echo "upload smoke OK"
