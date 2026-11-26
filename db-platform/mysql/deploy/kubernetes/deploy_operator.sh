#!/usr/bin/env bash
# Helm 4: retry a field-ownership conflict on redeploy (platform/lib/helm_compat.sh)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../platform/lib/helm_compat.sh"
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/mysql.env"

NAMESPACE="${MYSQL_NAMESPACE}"
HELM_RELEASE="pxc-operator"
HELM_CHART="percona/pxc-operator"
HELM_VERSION="1.17.0"
VALUES_FILE="${ROOT_DIR}/db-platform/mysql/manifests/operator/values.yaml"
OPERATOR_DEPLOYMENT="pxc-operator"
WEBHOOK_NAME="percona-xtradbcluster-webhook"

echo "=========================================="
echo "DEPLOY PXC OPERATOR"
echo "=========================================="
echo

echo "[STEP] Configure Helm repository"
helm repo add percona https://percona.github.io/percona-helm-charts/ >/dev/null 2>&1 || true
helm repo update

echo
echo "[STEP] Check existing operator"

operator_exists=false

if kubectl get deployment "${OPERATOR_DEPLOYMENT}" \
  -n "${NAMESPACE}" \
  >/dev/null 2>&1; then
  operator_exists=true
  echo "[INFO] Existing PXC operator deployment detected"
else
  echo "[INFO] PXC operator deployment not present"
fi

echo
echo "[STEP] Handle stale webhook"

if [[ "${operator_exists}" == "false" ]]; then
  echo "[INFO] Operator is absent; remove any stale webhook configuration"
  kubectl delete validatingwebhookconfiguration "${WEBHOOK_NAME}" \
    --ignore-not-found=true
else
  echo "[INFO] Existing operator preserved; webhook left untouched"
fi

echo
echo "[STEP] Deploy / reconcile PXC operator"

helm upgrade \
  --install \
  "${HELM_RELEASE}" \
  "${HELM_CHART}" \
  --version "${HELM_VERSION}" \
  --namespace "${NAMESPACE}" \
  --create-namespace \
  -f "${VALUES_FILE}"

echo
echo "[STEP] Wait for operator rollout"

kubectl rollout status deployment/"${OPERATOR_DEPLOYMENT}" \
  -n "${NAMESPACE}" \
  --timeout=300s

echo
echo "[STEP] Verify operator"

kubectl get deployment "${OPERATOR_DEPLOYMENT}" \
  -n "${NAMESPACE}"

echo
echo "[OK] PXC operator deployment complete"
echo "[OK] Existing MySQL/PXC pods were not deleted"
