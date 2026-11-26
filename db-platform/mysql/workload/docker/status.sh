#!/usr/bin/env bash
set -euo pipefail

PID_FILE="/tmp/mysql_workload.pid"

if [ -f "$PID_FILE" ]; then
    PID=$(cat "$PID_FILE")
    if kill -0 "$PID" 2>/dev/null; then
        # dbplat-workload-docker: a live process is not proof -- the workload must be doing work
        source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_log_health.sh"
        workload_log_status mysql "/tmp/mysql_workload.log"
        exit 0
    fi
fi

echo "STATUS: IDLE"
