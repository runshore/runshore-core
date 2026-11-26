#!/usr/bin/env bash
set -euo pipefail

PID_FILE="/tmp/sybase_workload.pid"

if [ -f "$PID_FILE" ]; then
    PID=$(cat "$PID_FILE")
    if kill -0 "$PID" 2>/dev/null; then
        echo "STATUS: RUNNING (PID: $PID)"
        exit 0
    fi
fi

echo "STATUS: IDLE"
