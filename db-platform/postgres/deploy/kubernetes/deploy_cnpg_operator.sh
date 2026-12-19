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
# runshore-cnpg-pin-v1: pinned. Chart 0.29.2 = CloudNativePG 1.30.2, the version RunShore's PostgreSQL
# backup, PITR, failover and replication tests ran on. CloudNativePG 1.32.0 removes the built-in
# barmanObjectStore backups RunShore still uses, so never move this past the 1.31 line until PostgreSQL
# backups run through the Barman Cloud Plugin. Override for a test: CNPG_CHART_VERSION=<chart> bash ...
CNPG_CHART_VERSION="${CNPG_CHART_VERSION:-0.29.2}"
echo "[INFO] CloudNativePG chart ${CNPG_CHART_VERSION}"
helm upgrade --install cnpg \
    cnpg/cloudnative-pg \
    --version "${CNPG_CHART_VERSION}" \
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

# runshore-barman-plugin-v1: the Barman Cloud Plugin (and cert-manager) replace the built-in
# barmanObjectStore backups that CloudNativePG 1.32.0 removes. Same components on every scope.
bash "${SCRIPT_DIR}/deploy_barman_cloud_plugin.sh"
