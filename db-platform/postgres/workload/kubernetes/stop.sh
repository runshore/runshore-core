#!/usr/bin/env bash
set -Eeuo pipefail
# dbplat-workload-timer: cancel the deadline
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_timer.sh" disarm postgres || true

PID_FILE="/tmp/postgres_workload.pid"

if [[ -f "${PID_FILE}" ]]; then
    PID="$(cat "${PID_FILE}")"

    if [[ "${PID}" =~ ^[0-9]+$ ]] &&
       kill -0 "${PID}" 2>/dev/null
    then
        # dbplat-workload-failover: PID is the reconnect loop - stop it first (no
        # restart), then the kubectl exec / pgbench it started.
        CHILDREN="$(pgrep -P "${PID}" 2>/dev/null || true)"
        kill "${PID}" 2>/dev/null || true
        [[ -n "${CHILDREN}" ]] && kill ${CHILDREN} 2>/dev/null || true
    fi

    rm -f "${PID_FILE}"
fi

echo "[OK] PostgreSQL Kubernetes workload stopped"
echo "STATUS: STOPPED"
