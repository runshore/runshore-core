#!/usr/bin/env bash
set -euo pipefail

PID_FILE="/tmp/sybase_workload.pid"

echo "=== [SYBASE WORKLOAD] STOPPING ==="

if [ ! -f "$PID_FILE" ]; then
    echo "[INFO] No tracked workload PID active."
    exit 0
fi

PID=$(cat "$PID_FILE")
if kill -0 "$PID" 2>/dev/null; then
    echo "[INFO] Halting execution pipeline task tree (PID: $PID)..."
    kill -9 "$PID"
    pkill -f "isql" || true
    echo "[SUCCESS] Sybase operation layers successfully decoupled."
else
    echo "[INFO] Process ID target is already unlinked."
fi

rm -f "$PID_FILE"
