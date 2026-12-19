#!/usr/bin/env bash

set -Eeuo pipefail
# dbplat-workload-timer: show / enforce the deadline
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_timer.sh" check sybase || true

NAMESPACE="sybase"
DEPLOYMENT="platform-sybase"
CONTAINER_NAME="sybase"
PID_FILE="/tmp/sybase_workload.pid"

echo "SYBASE WORKLOAD STATUS"
echo "Namespace: ${NAMESPACE}"
echo "Deployment: ${DEPLOYMENT}"
echo "Container: ${CONTAINER_NAME}"

POD_NAME="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' |
    awk -v prefix="${DEPLOYMENT}-" '$0 ~ "^" prefix {print; exit}'
)"

if [[ -z "${POD_NAME}" ]]; then
    echo "STATUS: IDLE"
    exit 0
fi

echo "[INFO] Sybase pod: ${POD_NAME}"

if ! kubectl wait \
    --for=condition=Ready \
    "pod/${POD_NAME}" \
    -n "${NAMESPACE}" \
    --timeout=10s \
    >/dev/null 2>&1
then
    echo "STATUS: IDLE"
    exit 0
fi

if ! kubectl exec \
    -n "${NAMESPACE}" \
    -c "${CONTAINER_NAME}" \
    "${POD_NAME}" \
    -- bash -lc 'test -f /tmp/sybase_workload.pid'
then
    echo "STATUS: IDLE"
    exit 0
fi

REMOTE_PID="$(
    kubectl exec \
        -n "${NAMESPACE}" \
        -c "${CONTAINER_NAME}" \
        "${POD_NAME}" \
        -- bash -lc 'cat /tmp/sybase_workload.pid 2>/dev/null || true' |
    tr -d '[:space:]'
)"

if [[ "${REMOTE_PID}" =~ ^[0-9]+$ ]] &&
   kubectl exec \
       -n "${NAMESPACE}" \
       -c "${CONTAINER_NAME}" \
       "${POD_NAME}" \
       -- bash -lc "kill -0 ${REMOTE_PID}" \
       >/dev/null 2>&1
then
    # dbplat-workload-live: a live process is not proof -- rows must be going in
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/liveness.sh"
    sybase_workload_liveness "${NAMESPACE}" "${CONTAINER_NAME}" "${POD_NAME}" > /tmp/dbplat-wl-sybase.$$ || true
    WORKLOAD_HEALTH_DETAIL="$(sed -n 2p /tmp/dbplat-wl-sybase.$$)"
    case "$(sed -n 1p /tmp/dbplat-wl-sybase.$$; rm -f /tmp/dbplat-wl-sybase.$$)" in
        live)     echo "STATUS: RUNNING" ;;
        degraded) echo "STATUS: DEGRADED"   # dbplat-workload-degraded
                  echo "[WARN] Workload is running but barely working or mostly failing (${WORKLOAD_HEALTH_DETAIL:-low throughput}). Usually the database is struggling: check PLATFORM STATUS and the pods." ;;
        starting) echo "STATUS: STARTING" ;;
        *)        echo "STATUS: STALLED"
                  echo "[WARN] Workload is up but no rows went in during the last 30 s. Press STOP, then START." ;;
    esac
    echo "PID: ${REMOTE_PID}"
    exit 0
fi

kubectl exec \
    -n "${NAMESPACE}" \
    -c "${CONTAINER_NAME}" \
    "${POD_NAME}" \
    -- bash -lc "rm -f '${PID_FILE}'" \
    >/dev/null 2>&1 || true

echo "STATUS: IDLE"
exit 0
