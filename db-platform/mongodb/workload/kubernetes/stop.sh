#!/usr/bin/env bash

set -Eeuo pipefail
# dbplat-workload-timer: cancel the deadline
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_timer.sh" disarm mongodb || true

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

if kubectl --context "${KUBE_CONTEXT}" \
    get pod "${POD_NAME}" \
    -n "${NAMESPACE}" >/dev/null 2>&1
then
    kubectl --context "${KUBE_CONTEXT}" \
        delete pod "${POD_NAME}" \
        -n "${NAMESPACE}" \
        --wait=false

    echo "STATUS: STOPPING"
else
    echo "STATUS: IDLE"
fi
