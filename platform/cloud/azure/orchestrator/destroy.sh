#!/usr/bin/env bash

set -Eeuo pipefail
# Region for this cloud (setup / ADMIN); refuses a cluster DEPLOY into a new region while the old one exists
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_region.sh" azure destroy "${1:-}" || exit 1
# dbplat: deploy identity check
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/deploy_identity_guard.sh"
# Connect the azure CLI from setup / ADMIN first (same as setup and VALIDATE).
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_login.sh" azure --connect-only || true
deploy_identity_check azure show
# Terraform state in the cloud account + kubectl connected (works from any machine).
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_platform_access.sh" azure || exit 1
# dbplat-cloud-owner: refuse if another environment (Mac / Linux / Windows) owns this cloud
# (docs/design-decisions/cloud-ownership-guard.md); released after a verified-clean destroy
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_owner.sh" azure guard destroy "${1:-}" || exit 1

unset ARM_CLIENT_ID
unset ARM_CLIENT_SECRET
unset ARM_SUBSCRIPTION_ID
unset ARM_TENANT_ID
unset ARM_CLIENT_CERTIFICATE
unset ARM_CLIENT_CERTIFICATE_PATH
unset ARM_CLIENT_CERTIFICATE_PASSWORD
unset ARM_USE_MSI
unset ARM_USE_OIDC
unset ARM_OIDC_TOKEN
unset ARM_OIDC_TOKEN_FILE_PATH
unset ARM_FEDERATED_TOKEN_FILE
unset ARM_CLIENT_ASSERTION
unset ARM_CLIENT_ASSERTION_FILE

SCRIPT_DIR="$( cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"


cd "${ROOT_DIR}"
export CLOUD_ROOT="${ROOT_DIR}/platform/cloud"
export DATABASE_ROOT="${ROOT_DIR}/db-platform"
export OBSERVABILITY_ROOT="${ROOT_DIR}/observability"
export LOG_ROOT="${ROOT_DIR}/shared/logs"

source "${ROOT_DIR}/shared/env/platform.env"

source "${ROOT_DIR}/platform/lib/provider_context_guard.sh"

# --- Teardown verification (same contract as AWS) --------------------------
# After full-teardown actions, re-run this cloud's clean-check until it passes
# (deletions can finish asynchronously -- Azure resource groups especially),
# up to VERIFY_WAIT_SECONDS. The destroy FAILS if resources still remain.
AZURE_DESTROY_ACTION="${1:-}"
_azure_destroy_finalize() {
    local rc=$?
    trap - EXIT
    case "${AZURE_DESTROY_ACTION}" in
        kubernetes|infrastructure|full) ;;
        *) exit "${rc}" ;;
    esac
    # 2026-10-08: delete every resource group left (incl. dbplat-demo-rg); the loop below waits for it.
    bash "${ROOT_DIR}/platform/cloud/azure/destroy/purge_leftovers.sh" || true
    local check="${ROOT_DIR}/platform/cloud/azure/validation/check_clean.sh"
    local wait_s="${VERIFY_WAIT_SECONDS:-900}" waited=0 out
    echo
    echo "=================================================="
    echo " VERIFY AZURE TEARDOWN (up to $((wait_s / 60)) min)"
    echo "=================================================="
    [[ "${rc}" == "0" ]] || echo "[WARN] destroy steps exited ${rc} -- verifying anyway"
    while :; do
        if out="$(bash "${check}" 2>&1)"; then
            echo "${out}"
            echo "[OK] AZURE verified clean after destroy"
            # dbplat-cloud-owner: verified clean -> hand the cloud back
            bash "${ROOT_DIR}/platform/lib/cloud_owner.sh" azure release || true
            exit 0
        fi
        if (( waited >= wait_s )); then
            echo "${out}"
            echo "[FAIL] AZURE resources still exist ${waited}s after destroy -- see the report above"
            exit 1
        fi
        echo "[INFO] resources still present (${waited}s) -- deletion may still be in progress; re-checking in 60s"
        sleep "${VERIFY_INTERVAL_SECONDS:-60}"; waited=$((waited + ${VERIFY_INTERVAL_SECONDS:-60}))
    done
}
trap _azure_destroy_finalize EXIT

LOG_DIR="${LOG_ROOT}/azure"
mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
LOG_FILE="${LOG_DIR}/destroy_platform_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

ACTION="${1:-}"
REQUEST_TIMEOUT="${KUBECTL_REQUEST_TIMEOUT:-10s}"

export CLOUD_PROVIDER=azure
export SCOPE="azure"   # dbplat-cloud-scope: same as AWS -- every database/workload script it runs targets azure, never local minikube
export PLATFORM_TYPE=aks
export AZURE_EXPECTED_CONTEXT="${AZURE_EXPECTED_CONTEXT:-database-assessment-platform-aks}"


kubernetes_available() {
    command -v kubectl >/dev/null 2>&1 || return 1

    kubectl get --raw='/readyz' \
        --request-timeout="${REQUEST_TIMEOUT}" \
        >/dev/null 2>&1
}


ensure_kubernetes() {
    echo
    echo "[DEPENDENCY] Kubernetes"

    if kubernetes_available
    then
        echo "[OK] Kubernetes API reachable"
    provider_context_guard
        return 0
    fi

    echo "[ERROR] Kubernetes API unavailable"
    exit 1
}


run_destroy_script() {
    local label="$1"
    local script="$2"

    echo
    echo "[PLATFORM] ${label}"

    if [[ ! -f "${script}" ]]
    then
        echo "[ERROR] ${label} destroy script missing"
        echo "[ERROR] ${script}"
        exit 1
    fi

    bash "${script}"
}


run_infrastructure() {
    bash "${ROOT_DIR}/platform/lib/k8s_release_cloud_resources.sh" || true
    echo
    echo "[PLATFORM] Azure AKS"

    bash "${CLOUD_ROOT}/azure/bootstrap/destroy.sh"
}


run_kubernetes() {
    bash "${ROOT_DIR}/platform/lib/k8s_release_cloud_resources.sh" || true
    echo
    echo "[PLATFORM] Azure Kubernetes"

    bash "${CLOUD_ROOT}/azure/bootstrap/destroy.sh"

    destroy_resource_group
}


destroy_resource_group() {
    local rg_name="${AZURE_RESOURCE_GROUP:-database-assessment-platform-rg}"

    echo
    echo "[DEPENDENCY] Resource Group"

    if ! command -v az >/dev/null 2>&1; then
        echo "[WARN] az CLI not available -- skipping resource group cleanup"
        echo "[WARN] Remove manually if needed: ${rg_name}"
        return 0
    fi

    if ! az group show --name "${rg_name}" >/dev/null 2>&1; then
        echo "[OK] Resource group already absent: ${rg_name}"
        return 0
    fi

    echo "[INFO] Removing empty resource group: ${rg_name}"
    echo "[INFO] (fire-and-forget -- Azure resource group deletion can take"
    echo "[INFO]  several minutes; not blocking the rest of this script on it)"

    az group delete --name "${rg_name}" --yes --no-wait

    echo "[OK] Resource group deletion requested: ${rg_name}"
}


destroy_storage() {
    ensure_kubernetes

    echo
    echo "[DEPENDENCY] Storage"

    echo "[INFO] Azure AKS storage classes are managed by the AKS platform."

    if kubectl get storageclass >/dev/null 2>&1
    then
        kubectl get storageclass
    else
        echo "[OK] No StorageClasses available"
    fi

    echo "[OK] Azure storage lifecycle requires no repository-level destroy action"
}


destroy_metrics() {
    ensure_kubernetes

    echo
    echo "[DEPENDENCY] Metrics Server"

    if kubectl get deployment metrics-server \
        -n kube-system \
        >/dev/null 2>&1
    then
        echo "[INFO] Removing Metrics Server"

        kubectl delete deployment metrics-server \
            -n kube-system \
            --ignore-not-found=true \
            --wait=true

        kubectl delete service metrics-server \
            -n kube-system \
            --ignore-not-found=true

        kubectl delete serviceaccount metrics-server \
            -n kube-system \
            --ignore-not-found=true

        kubectl delete apiservice v1beta1.metrics.k8s.io \
            --ignore-not-found=true
    else
        echo "[OK] Metrics Server already absent"
    fi
}


destroy_postgres() {
    ensure_kubernetes

    run_destroy_script \
        "PostgreSQL" \
        "${DATABASE_ROOT}/postgres/deploy/kubernetes/destroy.sh"
}


destroy_mysql() {
    ensure_kubernetes

    run_destroy_script \
        "MySQL" \
        "${DATABASE_ROOT}/mysql/deploy/kubernetes/destroy.sh"
}


destroy_mongodb() {
    ensure_kubernetes

    run_destroy_script \
        "MongoDB" \
        "${DATABASE_ROOT}/mongodb/deploy/kubernetes/destroy.sh"
}


destroy_sybase() {
    # dbplat-sybase-local-only: same rule on every cloud (UI greys Sybase out too).
    echo
    echo "[PLATFORM] Sybase"
    echo "[SKIP] Sybase on Azure is available on request (it needs your licensed SAP"
    echo "       image in a private registry on Azure). Included now: Docker and local"
    echo "       Kubernetes. Nothing to destroy on Azure."
    return 0
}


destroy_pmm() {
    ensure_kubernetes

    run_destroy_script \
        "PMM" \
        "${OBSERVABILITY_ROOT}/pmm/deploy/kubernetes/destroy.sh"
}


destroy_newrelic() {
    ensure_kubernetes

    run_destroy_script \
        "New Relic" \
        "${OBSERVABILITY_ROOT}/newrelic/deploy/kubernetes/destroy.sh"
}


destroy_splunk() {
    ensure_kubernetes

    run_destroy_script \
        "Splunk" \
        "${OBSERVABILITY_ROOT}/splunk/deploy/kubernetes/destroy.sh"
}


destroy_full() {
    echo
    echo "=================================================="
    echo " FULL AZURE PLATFORM DESTRUCTION"
    echo "=================================================="

    ensure_kubernetes

    destroy_postgres
    destroy_mysql
    destroy_mongodb
    destroy_sybase

    destroy_pmm
    destroy_newrelic
    destroy_splunk

    destroy_metrics
    destroy_storage

    run_kubernetes
}


case "${ACTION}" in

    infrastructure)
        run_infrastructure
        ;;

    kubernetes)
        run_kubernetes
        ;;

    storage)
        destroy_storage
        ;;

    metrics)
        destroy_metrics
        ;;

    postgres)
        destroy_postgres
        ;;

    mysql)
        destroy_mysql
        ;;

    mongodb)
        destroy_mongodb
        ;;

    sybase)
        destroy_sybase
        ;;

    pmm)
        destroy_pmm
        ;;

    newrelic)
        destroy_newrelic
        ;;

    splunk)
        destroy_splunk
        ;;

    full)
        destroy_full
        ;;

    *)
        echo "Usage:"
        echo "  $0 infrastructure"
        echo "  $0 kubernetes"
        echo "  $0 storage"
        echo "  $0 metrics"
        echo "  $0 postgres"
        echo "  $0 mysql"
        echo "  $0 mongodb"
        echo "  $0 sybase"
        echo "  $0 pmm"
        echo "  $0 newrelic"
        echo "  $0 splunk"
        echo "  $0 full"
        exit 1
        ;;

esac
