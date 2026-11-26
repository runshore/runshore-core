#!/usr/bin/env bash
set -Eeuo pipefail
# dbplat-workload-timer: show / enforce the deadline
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/platform/lib/workload_timer.sh" check mysql || true

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

CONTAINER_NAME="mysql-assessment"
PID_FILE="/tmp/mysql_workload.pid"

NAMESPACE="mysql"
POD_NAME="mysql-sysbench-workload"

detect_scope() {
    local scope_file="${ROOT_DIR}/runtime/state/scope.json"

    if [[ -f "${scope_file}" ]]; then
        python3 -c "
import json
try:
    with open('${scope_file}') as f:
        print(json.load(f).get('provider', 'docker'))
except Exception:
    print('docker')
" 2>/dev/null || echo "docker"
    else
        echo "docker"
    fi
}

is_kubernetes_family_scope() {
    case "$1" in
        kubernetes|aws|azure|gcp)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

resolve_kubernetes_context() {
    local scope="$1"

    command -v jq >/dev/null 2>&1 || {
        echo "STATUS: ERROR"
        echo "[ERROR] jq is required for Kubernetes scope resolution." >&2
        exit 1
    }

    command -v kubectl >/dev/null 2>&1 || {
        echo "STATUS: ERROR"
        echo "[ERROR] kubectl is required." >&2
        exit 1
    }

    SCOPE="${scope}" source "${ROOT_DIR}/shared/env/resolve_scope.sh"

    if [[ -z "${KUBE_CONTEXT:-}" ]]; then
        echo "STATUS: ERROR"
        echo "[ERROR] No Kubernetes context resolved for SCOPE=${scope}." >&2
        exit 1
    fi
}

kubectl_scoped() {
    kubectl --context "${KUBE_CONTEXT}" "$@"
}

# dbplat-mysql-workload-live
source "${SCRIPT_DIR}/kubernetes/liveness.sh"

CURRENT_SCOPE="$(detect_scope)"

if is_kubernetes_family_scope "${CURRENT_SCOPE}"; then
    resolve_kubernetes_context "${CURRENT_SCOPE}"

    if ! kubectl_scoped get pod "${POD_NAME}" -n "${NAMESPACE}" >/dev/null 2>&1; then
        echo "STATUS: IDLE"
        exit 0
    fi

    deletion_ts="$(
        kubectl_scoped get pod "${POD_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.metadata.deletionTimestamp}' \
            2>/dev/null || echo ""
    )"

    if [[ -n "${deletion_ts}" ]]; then
        echo "STATUS: STOPPING"
        exit 0
    fi

    phase="$(
        kubectl_scoped get pod "${POD_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.status.phase}' \
            2>/dev/null || echo "Unknown"
    )"

    case "${phase}" in
        Running)
            # dbplat-mysql-workload-live: an up pod is not enough
            mysql_workload_liveness "${NAMESPACE}" "${POD_NAME}" > /tmp/dbplat-wl-mysql.$$ || true
            WORKLOAD_HEALTH_DETAIL="$(sed -n 2p /tmp/dbplat-wl-mysql.$$)"
            case "$(sed -n 1p /tmp/dbplat-wl-mysql.$$; rm -f /tmp/dbplat-wl-mysql.$$)" in
                live)     echo "STATUS: RUNNING" ;;
                degraded) echo "STATUS: DEGRADED"   # dbplat-workload-degraded
                          echo "[WARN] Workload is running but barely working or mostly failing (${WORKLOAD_HEALTH_DETAIL:-low throughput}). Usually the database is struggling: check PLATFORM STATUS and the pods." ;;
                starting) echo "STATUS: STARTING" ;;
                *)        echo "STATUS: STALLED"
                          echo "[WARN] Workload pod is up but sysbench did no transactions in the last 60 s. Press START to replace it." ;;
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

    exit 0
fi

# Docker path.
if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
    echo "STATUS: IDLE"
    exit 0
fi

if [[ -f "${PID_FILE}" ]]; then
    PID="$(cat "${PID_FILE}")"

    if kill -0 "${PID}" 2>/dev/null; then
        echo "STATUS: RUNNING"
        exit 0
    fi

    rm -f "${PID_FILE}"
fi

echo "STATUS: IDLE"
