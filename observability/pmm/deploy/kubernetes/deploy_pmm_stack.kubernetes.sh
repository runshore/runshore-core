#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# PMM KUBERNETES OBSERVABILITY STACK
#
# Scope-aware Kubernetes lifecycle.
#
# Local Kubernetes:
#   PMM Server
#   PMM Client
#   Database registrations only when the corresponding database resource
#   actually exists.
#
# Cloud Kubernetes:
#   Existing PMM server/client lifecycle remains unchanged.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

cd "${ROOT_DIR}"

###############################################################################
# SCOPE
###############################################################################

if [[ -z "${SCOPE:-}" ]]; then
    echo "[ERROR] SCOPE is required."
    echo
    echo "Examples:"
    echo "  SCOPE=kubernetes $0"
    echo "  SCOPE=vm         $0"
    echo "  SCOPE=aws        $0"
    echo "  SCOPE=azure      $0"
    echo "  SCOPE=gcp        $0"
    exit 1
fi

# Canonical repository scope resolution.
#
# This provides:
#   PLATFORM_TYPE
#   KUBE_CONTEXT
#
# Do not infer local/cloud from Kubernetes context names or API addresses.
source "${ROOT_DIR}/shared/env/resolve_scope.sh"

###############################################################################
# Environment
###############################################################################

PMM_ENV="${ROOT_DIR}/shared/env/pmm.env"

[[ -f "${PMM_ENV}" ]] || {
    echo "[ERROR] Missing PMM environment:"
    echo "        ${PMM_ENV}"
    exit 1
}

OBSERVABILITY_ROOT="${ROOT_DIR}/observability"
LOG_ROOT="${ROOT_DIR}/shared/logs"

export OBSERVABILITY_ROOT
export LOG_ROOT

# shellcheck disable=SC1090
source "${PMM_ENV}"

###############################################################################
# Kubernetes lifecycle scripts
###############################################################################

DEPLOY_PMM_SERVER="${ROOT_DIR}/observability/pmm/deploy/kubernetes/deploy_pmm.sh"
VALIDATE_PMM="${ROOT_DIR}/observability/pmm/deploy/kubernetes/validate.sh"

PMM_CLIENT_DEPLOY="${ROOT_DIR}/observability/pmm/registration/client/kubernetes/deploy.sh"
PMM_CLIENT_VALIDATE="${ROOT_DIR}/observability/pmm/registration/client/kubernetes/validate.sh"
PMM_WEB_ACCESS_SCRIPT="${ROOT_DIR}/observability/pmm/deploy/kubernetes/web_access.sh"

REGISTER_PXC="${ROOT_DIR}/observability/pmm/registration/kubernetes/mysql/register_pxc_service.sh"
REGISTER_POSTGRES="${ROOT_DIR}/observability/pmm/registration/kubernetes/postgres/register_cnpg_service.sh"
REGISTER_MONGODB="${ROOT_DIR}/observability/pmm/registration/kubernetes/mongodb/register_mongodb_replicaset.sh"

###############################################################################
# Functions
###############################################################################

check_script() {
    local script="$1"

    [[ -f "${script}" ]] || {
        echo "[ERROR] Required Kubernetes PMM script not found:"
        echo "        ${script}"
        exit 1
    }

    [[ -x "${script}" ]] || chmod +x "${script}"
}

kubernetes_available() {
    command -v kubectl >/dev/null 2>&1 || return 1

    kubectl \
        --context "${KUBE_CONTEXT}" \
        get --raw='/readyz' \
        --request-timeout="${KUBECTL_REQUEST_TIMEOUT:-10s}" \
        >/dev/null 2>&1
}

ensure_kubernetes() {
    echo
    echo "=================================================="
    echo " VALIDATE KUBERNETES"
    echo "=================================================="

    if ! kubernetes_available
    then
        echo "[ERROR] Kubernetes API is unavailable"
        echo "        Context: ${KUBE_CONTEXT}"
        exit 1
    fi

    echo "[OK] Kubernetes API reachable"
    echo "[INFO] Kubernetes context: ${KUBE_CONTEXT}"
}

has_kubernetes_resource() {
    local resource="$1"

    kubectl \
        --context "${KUBE_CONTEXT}" \
        get "${resource}" \
        -A \
        -o name \
        2>/dev/null |
        grep -q .
}

is_local_kubernetes() {
    case "${SCOPE}" in
        kubernetes)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

###############################################################################
# Main
###############################################################################

echo
echo "============================================================"
echo "        PMM OBSERVABILITY STACK DEPLOYMENT"
echo "============================================================"

echo
echo "[INFO] Scope        : ${SCOPE}"
echo "[INFO] Platform     : ${PLATFORM_TYPE}"
echo "[INFO] Kubernetes   : ${KUBE_CONTEXT}"

ensure_kubernetes

echo
echo "[1/8] Validating Kubernetes PMM lifecycle scripts..."

check_script "${DEPLOY_PMM_SERVER}"
check_script "${VALIDATE_PMM}"
check_script "${REGISTER_PXC}"
check_script "${REGISTER_POSTGRES}"
check_script "${REGISTER_MONGODB}"

if is_local_kubernetes
then
    check_script "${PMM_CLIENT_DEPLOY}"
    check_script "${PMM_CLIENT_VALIDATE}"
fi

echo "[OK] Required lifecycle scripts found."

###############################################################################
# PMM Server
###############################################################################

echo
echo "[2/8] Deploying PMM Server..."

bash "${DEPLOY_PMM_SERVER}"

###############################################################################
# PMM Server validation
###############################################################################

echo
echo "[3/8] Validating PMM Server..."

bash "${VALIDATE_PMM}"

###############################################################################
# PMM Client
###############################################################################

if is_local_kubernetes
then
    echo
    echo "[4/8] Deploying local Kubernetes PMM Client..."

    bash "${PMM_CLIENT_DEPLOY}"

    echo
    echo "[5/8] Validating local Kubernetes PMM Client..."

    bash "${PMM_CLIENT_VALIDATE}"
else
    echo
    echo "[4/8] Cloud Kubernetes detected"
    echo "[INFO] Existing cloud PMM client lifecycle remains unchanged."

    echo
    echo "[5/8] Skipping local PMM Client deployment"
fi

###############################################################################
# Kubernetes database registrations
###############################################################################

echo
echo "[6/8] Registering Kubernetes database services..."

echo
echo "[INFO] PostgreSQL / CNPG registration"

# dbplat-mongodb-qan: exact kinds -- "mongodb" matched nothing (the Percona kind is perconaservermongodb)
if has_kubernetes_resource "clusters.postgresql.cnpg.io"
then
    bash "${REGISTER_POSTGRES}"
else
    echo "[INFO] No Kubernetes PostgreSQL Cluster resources detected"
fi

echo
echo "[INFO] MySQL / PXC registration"

if has_kubernetes_resource "perconaxtradbcluster"
then
    bash "${REGISTER_PXC}"
else
    echo "[INFO] No Kubernetes PXC resources detected"
fi

echo
echo "[INFO] MongoDB registration"

if has_kubernetes_resource "perconaservermongodb"
then
    bash "${REGISTER_MONGODB}"
else
    echo "[INFO] No Kubernetes MongoDB resources detected"
fi

###############################################################################
# Final status
###############################################################################

echo
echo "[7/8] Kubernetes status"

kubectl \
    --context "${KUBE_CONTEXT}" \
    get pods -A

echo
kubectl \
    --context "${KUBE_CONTEXT}" \
    get svc -A

echo
echo "[8/9] PMM validation"

bash "${VALIDATE_PMM}"

echo
echo "============================================================"

echo
echo "[9/9] Ensuring PMM local web access..."

if [[ "${SCOPE}" == "kubernetes" ]]
then
    check_script "${PMM_WEB_ACCESS_SCRIPT}"

    KUBE_CONTEXT="${KUBE_CONTEXT}" \
    PMM_NAMESPACE="${PMM_NAMESPACE}" \
    PMM_SERVICE="${PMM_SERVICE_NAME:-monitoring-service}" \
    bash "${PMM_WEB_ACCESS_SCRIPT}" start

    echo "[OK] PMM UI available at https://127.0.0.1:${PMM_LOCAL_PORT:-18443}/graph/login"
else
    echo "[INFO] Local PMM web access is only created for SCOPE=kubernetes."
fi

echo "PMM Kubernetes Observability Stack deployed successfully."
echo "============================================================"

if is_local_kubernetes
then
    echo "[INFO] Scope      : LOCAL KUBERNETES"
    echo "[INFO] PMM Client : DEPLOYED"
else
    echo "[INFO] Scope      : CLOUD KUBERNETES"
    echo "[INFO] PMM Client : EXISTING CLOUD PATH"
fi
