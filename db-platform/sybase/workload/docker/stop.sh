#!/usr/bin/env bash

set -Eeuo pipefail
# dbplat-workload-timer: cancel the deadline
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_timer.sh" disarm sybase || true

PID_FILE="/tmp/sybase_workload.pid"

echo
echo "=================================================="
echo " STOP SYBASE WORKLOAD"
echo "=================================================="
echo

if [[ ! -f "${PID_FILE}" ]]; then
    echo "STATUS: IDLE"
    echo "[INFO] No tracked Sybase workload."
    exit 0
fi

PID="$(cat "${PID_FILE}" 2>/dev/null || true)"

if [[ ! "${PID}" =~ ^[0-9]+$ ]]; then
    echo "[WARN] Invalid PID file."
    rm -f "${PID_FILE}"
    echo "STATUS: IDLE"
    exit 0
fi

if kill -0 "${PID}" 2>/dev/null; then
    echo "[INFO] Stopping workload PID ${PID}..."

    kill "${PID}" 2>/dev/null || true

    for _ in {1..20}; do
        if ! kill -0 "${PID}" 2>/dev/null; then
            break
        fi
        sleep 0.25
    done

    if kill -0 "${PID}" 2>/dev/null; then
        echo "[WARN] Graceful stop timed out; forcing termination."
        kill -9 "${PID}" 2>/dev/null || true
    fi
else
    echo "[INFO] Workload PID ${PID} is already stopped."
fi

rm -f "${PID_FILE}"

echo
echo "STATUS: IDLE"
echo "[OK] Sybase workload stopped."
echo
echo "=================================================="
echo " SYBASE WORKLOAD STOPPED"
echo "=================================================="
