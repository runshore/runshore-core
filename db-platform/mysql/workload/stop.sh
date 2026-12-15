#!/usr/bin/env bash
set -Eeuo pipefail
# dbplat-workload-timer: cancel the deadline
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/platform/lib/workload_timer.sh" disarm mysql || true

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

NAMESPACE="mysql"
POD_NAME="mysql-sysbench-workload"

detect_scope() {
    if [[ -n "${SCOPE:-}" ]]; then
        printf '%s\n' "${SCOPE}"
        return
    fi
    local scope_file="${ROOT_DIR}/runtime/state/scope.json"

    if [[ -f "${scope_file}" ]]; then
        python3 -c "
import json
try:
    with open('${scope_file}') as f:
        print(json.load(f).get('provider', 'unset'))
except Exception:
    print('unset')
" 2>/dev/null || echo "unset"
    else
        echo "unset"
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

CURRENT_SCOPE="$(detect_scope)"

if is_kubernetes_family_scope "${CURRENT_SCOPE}"; then
    resolve_kubernetes_context "${CURRENT_SCOPE}"

    if kubectl_scoped get pod "${POD_NAME}" -n "${NAMESPACE}" >/dev/null 2>&1; then
        kubectl_scoped delete pod "${POD_NAME}" \
            -n "${NAMESPACE}" \
            --wait=false

        echo "STATUS: STOPPING"
    else
        echo "STATUS: IDLE"
    fi

    exit 0
fi

# runshore-containerd-no-docker: any other scope is rejected (fail closed).
echo "STATUS: ERROR"
echo "[ERROR] Scope '${CURRENT_SCOPE}' is not supported in the RunShore containerd edition (supported: kubernetes, aws, azure, gcp; Docker lives in runshore-v2)." >&2
exit 1
