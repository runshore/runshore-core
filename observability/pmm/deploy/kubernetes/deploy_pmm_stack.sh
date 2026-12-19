#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
echo "ROOT_DIR=${ROOT_DIR} - stack-1"

cd "${ROOT_DIR}"

###############################################################################
# Environment
###############################################################################

PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
PMM_ENV="${ROOT_DIR}/shared/env/pmm.env"

export OBSERVABILITY_ROOT="${ROOT_DIR}/observability"
export LOG_ROOT="${ROOT_DIR}/shared/logs"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/pmm.env"

PMM_SERVER="${ROOT_DIR}/observability/pmm/deploy/kubernetes/deploy_pmm.sh"
PMM_SERVER_VALIDATE="${ROOT_DIR}/observability/pmm/deploy/kubernetes/validate.sh"
PMM_CLIENT="${ROOT_DIR}/observability/pmm/registration/client/kubernetes/deploy.sh"
PMM_CLIENT_VALIDATE="${ROOT_DIR}/observability/pmm/registration/client/kubernetes/validate.sh"

check_script() {
    [[ -f "$1" ]] || { echo "[ERROR] Missing: $1"; exit 1; }
    [[ -x "$1" ]] || chmod +x "$1"
}

echo
echo "============================================================"
echo "        PMM KUBERNETES OBSERVABILITY STACK"
echo "============================================================"

kubectl get --raw='/readyz' --request-timeout="${KUBECTL_REQUEST_TIMEOUT:-10s}" >/dev/null
echo "[OK] Kubernetes API reachable"

echo "[1/6] Validating Kubernetes lifecycle scripts"
check_script "${PMM_SERVER}"
check_script "${PMM_SERVER_VALIDATE}"
check_script "${PMM_CLIENT}"
check_script "${PMM_CLIENT_VALIDATE}"
echo "[OK] All Kubernetes lifecycle scripts found."

echo "[2/6] Deploying PMM Server"
bash "${PMM_SERVER}"

echo "[3/6] Validating PMM Server"
bash "${PMM_SERVER_VALIDATE}"

echo "[4/6] Deploying PMM Client"
bash "${PMM_CLIENT}"

echo "[5/6] Validating PMM Client"
bash "${PMM_CLIENT_VALIDATE}"

echo "[6/6] Final Kubernetes status"
kubectl get statefulset -n "${PMM_NAMESPACE}"
kubectl get deployment -n "${PMM_NAMESPACE}"
kubectl get pods -n "${PMM_NAMESPACE}"
kubectl get svc -n "${PMM_NAMESPACE}"
kubectl get pvc -n "${PMM_NAMESPACE}"

echo
echo "============================================================"
echo "PMM Kubernetes Observability Stack CONVERGED."
echo "============================================================"
