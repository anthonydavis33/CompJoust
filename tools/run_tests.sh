#!/usr/bin/env bash
# Runs the headless determinism suite on Linux/macOS (or Git Bash).
#   tools/run_tests.sh            verify
#   tools/run_tests.sh --record   re-record golden replays, then verify
# Set GODOT to your Godot executable (default: godot on PATH).
set -euo pipefail
GODOT="${GODOT:-godot}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$GODOT" --headless --path "$ROOT" --import >/dev/null 2>&1 || true
if [[ "${1:-}" == "--record" ]]; then
  exec "$GODOT" --headless --path "$ROOT" -s res://tests/run_determinism.gd -- --record
fi
exec "$GODOT" --headless --path "$ROOT" -s res://tests/run_determinism.gd
