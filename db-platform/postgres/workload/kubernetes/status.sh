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
        # dbplat-workload-live: a live process is not proof -- pgbench must be doing transactions
        WL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
        source "${WL_DIR}/liveness.sh"
        WL_LOG="$(cd "${WL_DIR}/../../../.." && pwd)/runtime/logs/platform/workload_platform_postgres_kubernetes.log"
        postgres_workload_liveness "${WL_LOG}" > /tmp/dbplat-wl-postgres.$$ || true
        WORKLOAD_HEALTH_DETAIL="$(sed -n 2p /tmp/dbplat-wl-postgres.$$)"
        case "$(sed -n 1p /tmp/dbplat-wl-postgres.$$; rm -f /tmp/dbplat-wl-postgres.$$)" in
            live)     echo "STATUS: RUNNING" ;;
            degraded) echo "STATUS: DEGRADED"   # dbplat-workload-degraded
                      echo "[WARN] Workload is running but barely working or mostly failing (${WORKLOAD_HEALTH_DETAIL:-low throughput}). Usually the database is struggling: check PLATFORM STATUS and the pods." ;;
            starting) echo "STATUS: STARTING" ;;
            *)        echo "STATUS: STALLED"
                      echo "[WARN] pgbench is up but did no transactions in the last 30 s. Press STOP, then START." ;;
        esac
        echo "PID: ${PID}"
        exit 0
    fi
fi

echo "STATUS: IDLE"
