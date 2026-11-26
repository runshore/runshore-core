#!/usr/bin/env bash

set -Eeuo pipefail
# dbplat-workload-timer: show / enforce the deadline
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_timer.sh" check mongodb || true

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

NAMESPACE="mongodb"
POD_NAME="mongodb-ycsb-workload"

detect_scope() {
    if [[ -n "${SCOPE:-}" ]]; then
        printf '%s\n' "${SCOPE}"
        return
    fi

    python3 - "${ROOT_DIR}/runtime/state/scope.json" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding="utf-8") as handle:
        print(json.load(handle).get("provider", "docker"))
except Exception:
    print("docker")
PY
}

CURRENT_SCOPE="$(detect_scope)"

SCOPE="${CURRENT_SCOPE}" source "${ROOT_DIR}/shared/env/resolve_scope.sh"

if [[ -z "${KUBE_CONTEXT:-}" ]]; then
    echo "STATUS: ERROR"
    echo "[ERROR] No Kubernetes context resolved for SCOPE=${CURRENT_SCOPE}."
    exit 1
fi

if ! kubectl --context "${KUBE_CONTEXT}" \
    get pod "${POD_NAME}" \
    -n "${NAMESPACE}" >/dev/null 2>&1
then
    echo "STATUS: IDLE"
    exit 0
fi

deletion_timestamp="$(
    kubectl --context "${KUBE_CONTEXT}" \
        get pod "${POD_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.metadata.deletionTimestamp}' \
        2>/dev/null || true
)"

if [[ -n "${deletion_timestamp}" ]]; then
    echo "STATUS: STOPPING"
    exit 0
fi

phase="$(
    kubectl --context "${KUBE_CONTEXT}" \
        get pod "${POD_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.status.phase}' \
        2>/dev/null || echo "Unknown"
)"

case "${phase}" in
    Running)
        # dbplat-workload-live: a running pod is not proof -- YCSB must be doing operations
        source "${SCRIPT_DIR}/liveness.sh"
        mongodb_workload_liveness "${KUBE_CONTEXT}" "${NAMESPACE}" "${POD_NAME}" > /tmp/dbplat-wl-mongodb.$$ || true
        WORKLOAD_HEALTH_DETAIL="$(sed -n 2p /tmp/dbplat-wl-mongodb.$$)"
        case "$(sed -n 1p /tmp/dbplat-wl-mongodb.$$; rm -f /tmp/dbplat-wl-mongodb.$$)" in
            live)     echo "STATUS: RUNNING" ;;
            degraded) echo "STATUS: DEGRADED"   # dbplat-workload-degraded
                      echo "[WARN] Workload is running but barely working or mostly failing (${WORKLOAD_HEALTH_DETAIL:-low throughput}). Usually the database is struggling: check PLATFORM STATUS and the pods." ;;
            starting) echo "STATUS: STARTING" ;;
            *)        echo "STATUS: STALLED"
                      echo "[WARN] Workload pod is up but YCSB did no operations in the last 60 s. Press STOP, then START." ;;
        esac
        ;;
    Pending)
        echo "STATUS: STARTING"
        ;;
    Failed)
        echo "STATUS: ERROR"
        ;;
    Succeeded)
        echo "STATUS: IDLE"
        ;;
    *)
        echo "STATUS: IDLE"
        ;;
esac
