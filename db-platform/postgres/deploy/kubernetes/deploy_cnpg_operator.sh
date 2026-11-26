#!/usr/bin/env bash
# Helm 4: retry a field-ownership conflict on redeploy (platform/lib/helm_compat.sh)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../platform/lib/helm_compat.sh"
set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"

echo
echo "========================================"
echo " Deploy CloudNativePG Operator"
echo "========================================"

#
# Validate prerequisites
#
command -v kubectl >/dev/null
command -v helm >/dev/null

kubectl get --raw='/readyz' >/dev/null

#
# Add Helm repository
#
helm repo add cnpg https://cloudnative-pg.github.io/charts >/dev/null 2>&1 || true
helm repo update >/dev/null

#
# Create namespace
#
kubectl get namespace cnpg-system >/dev/null 2>&1 \
|| kubectl create namespace cnpg-system

#
# Install / Upgrade operator
#
helm upgrade --install cnpg \
    cnpg/cloudnative-pg \
    --namespace cnpg-system \
    --wait \
    --timeout 10m

#
# Validate deployment
#
kubectl rollout status deployment/cnpg-cloudnative-pg \
    -n cnpg-system \
    --timeout=300s

echo
kubectl get pods -n cnpg-system

echo
echo "[PASS] CloudNativePG Operator is Ready."
