#!/usr/bin/env bash
_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"  # portable repository root
# dbplat-forward-gone: set BEFORE the web-access step below uses it (was set after it, so the
# PMM web link was never stopped on DESTROY)
PMM_WEB_ACCESS_SCRIPT="${_REPO_ROOT}/observability/pmm/deploy/kubernetes/web_access.sh"


###############################################################################
# PMM LOCAL WEB ACCESS
###############################################################################

echo
echo "[STEP PMM WEB ACCESS] Stop local PMM port-forward"

if [[ -f "${PMM_WEB_ACCESS_SCRIPT}" ]]
then
    KUBE_CONTEXT="${KUBE_CONTEXT:-$(kubectl config current-context 2>/dev/null || true)}" \
    PMM_NAMESPACE="${PMM_NAMESPACE:-pmm}" \
    PMM_SERVICE="${PMM_SERVICE:-monitoring-service}" \
    bash "${PMM_WEB_ACCESS_SCRIPT}" stop || true

    echo "[OK] PMM local web access stopped."
else
    echo "[INFO] PMM web-access lifecycle script not present."
fi

set -Eeuo pipefail


export SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PMM_WEB_ACCESS_SCRIPT="${_REPO_ROOT}/observability/pmm/deploy/kubernetes/web_access.sh"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
export OBSERVABILITY_ROOT="${ROOT_DIR}/observability"
LOG_ROOT="${ROOT_DIR}/shared/logs"

cd "${ROOT_DIR}"
export OBSERVABILITY_ROOT
export LOG_ROOT

DESTROY_SCRIPT="${SCRIPT_DIR}/destroy_pmm.sh"

[[ -f "${DESTROY_SCRIPT}" ]] || {
    echo "[ERROR] PMM destroy implementation missing: ${DESTROY_SCRIPT}"
    exit 1
}

exec bash "${DESTROY_SCRIPT}" "$@"
