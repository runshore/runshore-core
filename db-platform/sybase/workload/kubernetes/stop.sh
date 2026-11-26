#!/usr/bin/env bash

set -Eeuo pipefail
# dbplat-workload-timer: cancel the deadline
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_timer.sh" disarm sybase || true

NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"
CONTAINER_NAME="${SYBASE_KUBERNETES_CONTAINER:-sybase}"

PID_FILE="/tmp/sybase_workload.pid"

echo
echo "=================================================="
echo " STOP SYBASE WORKLOAD"
echo "=================================================="
echo
echo "Scope      : kubernetes"
echo "Namespace  : ${NAMESPACE}"
echo "Deployment : ${DEPLOYMENT}"
echo "Container  : ${CONTAINER_NAME}"
echo

command -v kubectl >/dev/null 2>&1 || {
    echo "[ERROR] kubectl unavailable"
    exit 1
}

POD_NAME="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' |
    grep '^platform-sybase-' |
    head -1 || true
)"

# dbplat-idempotent-stop: no Sybase pod means there is no workload to stop.
[[ -n "${POD_NAME}" ]] || {
    echo "STATUS: STOPPED"
    echo "[OK] No Sybase pod -- nothing to stop."
    exit 0
}

echo "[INFO] Sybase pod: ${POD_NAME}"

kubectl wait \
    --for=condition=Ready \
    "pod/${POD_NAME}" \
    -n "${NAMESPACE}" \
    --timeout=120s \
    >/dev/null

echo "[OK] Sybase pod Ready"

REMOTE_PID="$(
    kubectl exec \
        -n "${NAMESPACE}" \
        -c "${CONTAINER_NAME}" \
        "${POD_NAME}" \
        -- bash -lc "cat '${PID_FILE}' 2>/dev/null || true"
)"

if [[ -z "${REMOTE_PID}" ]]; then
    echo "STATUS: IDLE"
    echo "[INFO] No tracked Sybase workload."
    exit 0
fi

if [[ ! "${REMOTE_PID}" =~ ^[0-9]+$ ]]; then
    echo "[WARN] Invalid workload PID: ${REMOTE_PID}"

    kubectl exec \
        -n "${NAMESPACE}" \
        -c "${CONTAINER_NAME}" \
        "${POD_NAME}" \
        -- bash -lc "rm -f '${PID_FILE}'"

    echo "STATUS: IDLE"
    exit 0
fi

if ! kubectl exec \
    -n "${NAMESPACE}" \
    -c "${CONTAINER_NAME}" \
    "${POD_NAME}" \
    -- bash -lc "kill -0 ${REMOTE_PID}" \
    >/dev/null 2>&1
then
    echo "[INFO] Workload PID ${REMOTE_PID} is already stopped."

    kubectl exec \
        -n "${NAMESPACE}" \
        -c "${CONTAINER_NAME}" \
        "${POD_NAME}" \
        -- bash -lc "rm -f '${PID_FILE}'"

    echo "STATUS: IDLE"
    exit 0
fi

echo "[INFO] Stopping workload PID ${REMOTE_PID}..."

kubectl exec \
    -n "${NAMESPACE}" \
    -c "${CONTAINER_NAME}" \
    "${POD_NAME}" \
    -- bash -lc "kill ${REMOTE_PID}" \
    >/dev/null 2>&1 || true

for _ in {1..20}; do
    if ! kubectl exec \
        -n "${NAMESPACE}" \
        -c "${CONTAINER_NAME}" \
        "${POD_NAME}" \
        -- bash -lc "kill -0 ${REMOTE_PID}" \
        >/dev/null 2>&1
    then
        break
    fi

    sleep 0.25
done

if kubectl exec \
    -n "${NAMESPACE}" \
    -c "${CONTAINER_NAME}" \
    "${POD_NAME}" \
    -- bash -lc "kill -0 ${REMOTE_PID}" \
    >/dev/null 2>&1
then
    echo "[WARN] Graceful stop timed out."
    echo "[INFO] Forcing workload PID ${REMOTE_PID} to terminate."

    kubectl exec \
        -n "${NAMESPACE}" \
        -c "${CONTAINER_NAME}" \
        "${POD_NAME}" \
        -- bash -lc "kill -9 ${REMOTE_PID}" \
        >/dev/null 2>&1 || true
fi

kubectl exec \
    -n "${NAMESPACE}" \
    -c "${CONTAINER_NAME}" \
    "${POD_NAME}" \
    -- bash -lc "rm -f '${PID_FILE}'"

if kubectl exec \
    -n "${NAMESPACE}" \
    -c "${CONTAINER_NAME}" \
    "${POD_NAME}" \
    -- bash -lc "kill -0 ${REMOTE_PID}" \
    >/dev/null 2>&1
then
    echo "[ERROR] Workload PID ${REMOTE_PID} is still running."
    exit 1
fi

echo
echo "STATUS: IDLE"
echo "[OK] Sybase workload stopped."
echo "[OK] ASE deployment remains running."
echo
echo "=================================================="
echo " SYBASE WORKLOAD STOPPED"
echo "=================================================="
