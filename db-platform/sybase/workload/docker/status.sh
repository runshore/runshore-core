#!/usr/bin/env bash

set -Eeuo pipefail
# dbplat-workload-timer: show / enforce the deadline
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_timer.sh" check sybase || true

PID_FILE="/tmp/sybase_workload.pid"

if [[ ! -f "${PID_FILE}" ]]; then
    echo "STATUS: IDLE"
    exit 0
fi

PID="$(cat "${PID_FILE}" 2>/dev/null || true)"

if [[ "${PID}" =~ ^[0-9]+$ ]] &&
   kill -0 "${PID}" 2>/dev/null
then
    # dbplat-workload-docker: a live process is not proof -- the workload must be doing work
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_log_health.sh"
    workload_log_status sybase "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/runtime/logs/platform/workload_platform_sybase_docker.log"
    echo "PID: ${PID}"
    exit 0
fi

rm -f "${PID_FILE}"

echo "STATUS: IDLE"
