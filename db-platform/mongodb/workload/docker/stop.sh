#!/usr/bin/env bash
set -Eeuo pipefail
# dbplat-workload-timer: cancel the deadline
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_timer.sh" disarm mongodb || true

PID_FILE="/tmp/mongodb_workload.pid"
PORT_FORWARD_PID_FILE="/tmp/mongodb_workload_port_forward.pid"

echo
echo "=================================================="
echo " MONGODB YCSB WORKLOAD STOP"
echo "=================================================="
echo

if [[ -f "${PID_FILE}" ]]; then
    PID="$(cat "${PID_FILE}")"

    if [[ "${PID}" =~ ^[0-9]+$ ]] &&
       kill -0 "${PID}" 2>/dev/null
    then
        echo "[INFO] Stopping YCSB process: ${PID}"
        kill "${PID}" 2>/dev/null || true
    fi

    rm -f "${PID_FILE}"
fi

if [[ -f "${PORT_FORWARD_PID_FILE}" ]]; then
    PF_PID="$(cat "${PORT_FORWARD_PID_FILE}")"

    if [[ "${PF_PID}" =~ ^[0-9]+$ ]] &&
       kill -0 "${PF_PID}" 2>/dev/null
    then
        echo "[INFO] Stopping MongoDB port-forward: ${PF_PID}"
        kill "${PF_PID}" 2>/dev/null || true
    fi

    rm -f "${PORT_FORWARD_PID_FILE}"
fi

echo "[OK] MongoDB YCSB workload stopped"
echo "STATUS: STOPPED"
