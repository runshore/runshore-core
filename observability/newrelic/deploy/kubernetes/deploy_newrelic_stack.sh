#!/usr/bin/env bash
# Helm 4: retry a field-ownership conflict on redeploy (platform/lib/helm_compat.sh)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../platform/lib/helm_compat.sh"

set -Eeuo pipefail

###############################################################################
# Directories
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
SETTINGS_ENV="${ROOT_DIR}/platform/env/settings.env"

###############################################################################
# Environment
###############################################################################

if [[ -f "${PLATFORM_ENV}" ]]; then
    source "${PLATFORM_ENV}"
fi

if [[ -f "${SETTINGS_ENV}" ]]; then
    set -a
    source "${SETTINGS_ENV}"
    set +a
fi

source "${ROOT_DIR}/observability/newrelic/shared/env/newrelic.env"
source "${ROOT_DIR}/shared/env/newrelic.local.env"

NEWRELIC_NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"
NEWRELIC_RELEASE="${NEWRELIC_RELEASE:-newrelic-bundle}"
NEWRELIC_CHART="${NEWRELIC_CHART:-newrelic/nri-bundle}"

MYSQL_NAMESPACE="${MYSQL_NAMESPACE:-mysql}"
PXC_NAME="${PXC_NAME:-pxc-db}"

NEWRELIC_MYSQL_REGISTER_SCRIPT="${ROOT_DIR}/observability/newrelic/registration/kubernetes/mysql/register.sh"

###############################################################################
# Logging
###############################################################################

LOG_DIR="${ROOT_DIR}/runtime/logs/newrelic"
mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
LOG_FILE="${LOG_DIR}/deploy_newrelic_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# Helpers
###############################################################################

fail() {
    echo "[ERROR] $*" >&2
    exit 1
}

###############################################################################
# Banner
###############################################################################

echo
echo "=================================================="
echo " DEPLOY NEW RELIC STACK"
echo "=================================================="

: "${NRIA_LICENSE_KEY:?NRIA_LICENSE_KEY not set}"

###############################################################################
# STEP 1 — Validate Kubernetes
###############################################################################

echo
echo "[STEP 1] Validate Kubernetes"

kubectl cluster-info >/dev/null 2>&1 ||
    fail "Kubernetes cluster is unavailable"

echo "[OK] Kubernetes reachable"

###############################################################################
# STEP 2 — Validate Helm
###############################################################################

echo
echo "[STEP 2] Validate Helm"

command -v helm >/dev/null 2>&1 ||
    fail "helm unavailable"

echo "[OK] Helm available"

###############################################################################
# STEP 3 — Validate registration workflows
###############################################################################

echo
echo "[STEP 3] Validate registration workflows"

if [[ -f "${NEWRELIC_MYSQL_REGISTER_SCRIPT}" ]]; then
    echo "[OK] Kubernetes MySQL registration script found"
else
    fail "Kubernetes MySQL registration script missing: ${NEWRELIC_MYSQL_REGISTER_SCRIPT}"
fi

###############################################################################
# STEP 4 — Create namespace
###############################################################################

echo
echo "[STEP 4] Create Namespace"

kubectl create namespace "${NEWRELIC_NAMESPACE}" \
    --dry-run=client \
    -o yaml |
    kubectl apply -f -

kubectl get namespace "${NEWRELIC_NAMESPACE}" >/dev/null

echo "[OK] Namespace ${NEWRELIC_NAMESPACE} ready"

###############################################################################
# STEP 5 — Create license secret
###############################################################################

echo
echo "[STEP 5] Create License Secret"

kubectl create secret generic newrelic-license-key \
    -n "${NEWRELIC_NAMESPACE}" \
    --from-literal=license-key="${NRIA_LICENSE_KEY}" \
    --dry-run=client \
    -o yaml |
    kubectl apply -f -

echo "[OK] New Relic license secret ready"

###############################################################################
# STEP 6 — Configure Helm repository
###############################################################################

echo
echo "[STEP 6] Configure Helm Repository"

helm repo add newrelic \
    https://helm-charts.newrelic.com \
    >/dev/null 2>&1 || true

helm repo update

echo "[OK] New Relic Helm repository ready"

###############################################################################
# STEP 7 — Deploy New Relic
###############################################################################

echo
echo "[STEP 7] Deploy New Relic"

helm upgrade --install "${NEWRELIC_RELEASE}" \
    "${NEWRELIC_CHART}" \
    -n "${NEWRELIC_NAMESPACE}" \
    --set global.licenseKey="${NRIA_LICENSE_KEY}" \
    --set global.cluster="${PLATFORM_TYPE}" \
    --set kube-state-metrics.enabled=true \
    --set newrelic-infrastructure.enabled=true \
    `# privileged=true (chart default, as every other New Relic deploy): agent 1.80.x as non-root` \
    `# crash-loops on its data folder -- github.com/newrelic/infrastructure-agent/issues/2333` \
    --set newrelic-infrastructure.privileged=true \
    --set logging.enabled=true \
    --wait \
    --timeout=1800s

echo "[OK] New Relic Helm release deployed"

###############################################################################
# STEP 8 — Validate New Relic
###############################################################################

echo
echo "[STEP 8] Validate New Relic"

kubectl get pods -n "${NEWRELIC_NAMESPACE}"

kubectl wait \
    --for=condition=Ready \
    pods \
    --all \
    -n "${NEWRELIC_NAMESPACE}" \
    --timeout=1800s

kubectl get daemonset \
    newrelic-bundle-nrk8s-kubelet \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null

echo "[OK] New Relic agents ready"

###############################################################################
# STEP 9 — Automatic MySQL/PXC collection
###############################################################################

echo
echo "[STEP 9] Converge MySQL collection"

if kubectl get pxc "${PXC_NAME}" \
    -n "${MYSQL_NAMESPACE}" \
    >/dev/null 2>&1
then
    echo "[INFO] PXC detected: ${MYSQL_NAMESPACE}/${PXC_NAME}"
    echo "[INFO] Registering PXC MySQL telemetry into New Relic..."

    bash "${NEWRELIC_MYSQL_REGISTER_SCRIPT}"

    echo "[OK] MySQL collection converged"
else
    echo "[INFO] No PXC cluster detected"
    echo "[INFO] MySQL collection skipped"
fi

###############################################################################
# STEP 10 — Final validation
###############################################################################

echo
echo "[STEP 10] Final validation"

kubectl get pods -n "${NEWRELIC_NAMESPACE}"

kubectl get daemonset \
    newrelic-bundle-nrk8s-kubelet \
    -n "${NEWRELIC_NAMESPACE}"

if kubectl get pxc "${PXC_NAME}" \
    -n "${MYSQL_NAMESPACE}" \
    >/dev/null 2>&1
then
    MYSQL_CONFIG="$(
        kubectl get configmap \
            newrelic-bundle-nrk8s-integrations-cfg \
            -n "${NEWRELIC_NAMESPACE}" \
            -o jsonpath='{.data.mysql-config\.yml}' \
            2>/dev/null || true
    )"

    [[ -n "${MYSQL_CONFIG}" ]] ||
        fail "mysql-config.yml missing after MySQL registration"

    grep -q 'name: nri-mysql' <<< "${MYSQL_CONFIG}" ||
        fail "nri-mysql missing from New Relic integration configuration"

    grep -q "HOSTNAME:" <<< "${MYSQL_CONFIG}" ||
        fail "MySQL collector hostname missing from configuration"

    echo "[OK] nri-mysql configuration validated"
fi

###############################################################################
# Complete
###############################################################################

echo
echo "=================================================="
echo " NEW RELIC STACK READY"
echo "=================================================="
echo "[INFO] Namespace : ${NEWRELIC_NAMESPACE}"
echo "[INFO] Release   : ${NEWRELIC_RELEASE}"
echo "[INFO] Log       : ${LOG_FILE}"
echo "=================================================="
