#!/usr/bin/env bash
# Helm 4: retry a field-ownership conflict on redeploy (platform/lib/helm_compat.sh)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../platform/lib/helm_compat.sh"

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

cd "${ROOT_DIR}"
source "${ROOT_DIR}/shared/env/platform.env"

NAMESPACE="${MONGODB_NAMESPACE:-mongodb}"
RELEASE="${MONGODB_OPERATOR_RELEASE:-psmdb-operator}"
CRD_RELEASE="${MONGODB_CRD_RELEASE:-psmdb-operator-crds}"
TIMEOUT="${MONGODB_OPERATOR_TIMEOUT:-300s}"
VALUES="${ROOT_DIR}/db-platform/mongodb/manifests/operator/values.yaml"

echo
echo "=========================================="
echo " DEPLOY PSMDB OPERATOR"
echo "=========================================="

echo
echo "[STEP 1] Validate tooling"
command -v kubectl >/dev/null 2>&1 || { echo "[ERROR] kubectl unavailable"; exit 1; }
command -v helm >/dev/null 2>&1 || { echo "[ERROR] helm unavailable"; exit 1; }
echo "[OK] Tooling available"

echo
echo "[STEP 2] Validate Kubernetes API"
kubectl get --raw='/readyz' --request-timeout=10s >/dev/null
echo "[OK] Kubernetes API reachable"

echo
echo "[STEP 3] Converge namespace"
kubectl create namespace "${NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -

echo
echo "[STEP 4] Converge Percona Helm repository"
helm repo add percona https://percona.github.io/percona-helm-charts/ --force-update
helm repo update

echo
echo "[STEP 5] Validate PSMDB charts"
helm show chart percona/psmdb-operator >/dev/null
helm show chart percona/psmdb-operator-crds >/dev/null
echo "[OK] Required PSMDB charts available"

echo
echo "[STEP 6] Converge PSMDB CRDs"
helm upgrade --install "${CRD_RELEASE}" \
    percona/psmdb-operator-crds \
    --version 1.23.0 \
    --namespace "${NAMESPACE}" \
    --wait \
    --timeout "${TIMEOUT}"

echo
echo "[STEP 7] Converge PSMDB operator"
helm upgrade --install "${RELEASE}" \
    percona/psmdb-operator \
    --version 1.23.1 \
    --namespace "${NAMESPACE}" \
    --values "${VALUES}" \
    --wait \
    --timeout "${TIMEOUT}"

echo
echo "[STEP 8] Validate operator rollout"
kubectl rollout status deployment/"${RELEASE}" \
    -n "${NAMESPACE}" \
    --timeout="${TIMEOUT}"

kubectl get deployment "${RELEASE}" -n "${NAMESPACE}"
kubectl get pods -n "${NAMESPACE}" -l app.kubernetes.io/instance="${RELEASE}" -o wide || true

echo
echo "[OK] PSMDB operator ready"
