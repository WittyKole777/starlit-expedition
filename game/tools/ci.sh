#!/usr/bin/env bash
# 本地/CI 门禁：单元与集成测试 + 数值回归；可选埋点上报冒烟（RUN_UPLOAD_SMOKE=1）。
set -euo pipefail
cd "$(dirname "$0")/.."

GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
export GODOT

echo "== 1/3 无头测试 =="
"$GODOT" --headless --path . --script res://tests/headless_test.gd

echo "== 2/3 数值回归 =="
python3 tools/numeric_regression.py

if [ "${RUN_UPLOAD_SMOKE:-0}" = "1" ]; then
	echo "== 3/3 埋点上报冒烟 =="
	bash tools/upload_smoke.sh
fi
