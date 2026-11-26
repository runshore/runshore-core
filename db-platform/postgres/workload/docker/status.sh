#!/usr/bin/env bash
set -Eeuo pipefail
# dbplat-workload-timer: show / enforce the deadline
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_timer.sh" check postgres || true

PID_FILE="/tmp/postgres_workload.pid"

if [[ -f "${PID_FILE}" ]]; then
    PID="$(cat "${PID_FILE}")"

    if [[ "${PID}" =~ ^[0-9]+$ ]] &&
       kill -0 "${PID}" 2>/dev/null
    then
        # dbplat-workload-docker: a live process is not proof -- the workload must be doing work
        source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_log_health.sh"
        workload_log_status postgres "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/runtime/logs/platform/workload_platform_postgres_docker.log"
        echo "PID: ${PID}"
        exit 0
    fi
fi

echo "STATUS: IDLE"
