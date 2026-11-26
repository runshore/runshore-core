#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"
ROOT_DIR="$( cd "${SCRIPT_DIR}/../../../.." && pwd)"

PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
[ -f "${PLATFORM_ENV}" ] && source "${PLATFORM_ENV}"

LOG_DIR="${LOG_ROOT:-${ROOT_DIR}/runtime/logs}/newrelic"
mkdir -p "${LOG_DIR}"
TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
LOG_FILE="${LOG_DIR}/destroy_newrelic_${TIMESTAMP}.log"
exec > >(tee -a "${LOG_FILE}") 2>&1

echo
echo "=================================================="
echo " DESTROY NEW RELIC STACK (KUBERNETES)"
echo "=================================================="

# The two files this replaced (destroy.sh, destroy_newrelic.sh) were both
# genuinely Docker-only despite living under deploy/kubernetes/ — neither
# contained a single kubectl or helm command, confirmed via `bash -x`
# trace. This is the real Kubernetes-scope teardown, using exactly the
# two commands already manually proven correct twice tonight against
# both Docker Desktop and k3d.

echo
echo "[STEP 1] Validate Kubernetes"
kubectl cluster-info >/dev/null

echo
echo "[STEP 2] Check for existing release"
if ! helm status newrelic-bundle -n newrelic >/dev/null 2>&1; then
    echo "[OK] newrelic-bundle release not found — nothing to uninstall"
else
    echo "[STEP 3] Uninstall Helm release"
    helm uninstall newrelic-bundle -n newrelic
    echo "[OK] Release uninstalled"
fi

echo
echo "[STEP 4] Remove namespace"
if ! kubectl get namespace newrelic >/dev/null 2>&1; then
    echo "[OK] newrelic namespace already absent"
else
    kubectl delete namespace newrelic --wait=true --timeout=120s
    echo "[OK] Namespace removed"
fi

echo
echo "[STEP 5] Confirm teardown"
if kubectl get namespace newrelic >/dev/null 2>&1; then
    echo "[WARN] newrelic namespace still present — may still be terminating"
    kubectl get namespace newrelic
else
    echo "[OK] Confirmed: newrelic namespace does not exist"
fi

echo
echo "=================================================="
echo " NEW RELIC STACK DESTROYED"
echo "=================================================="
