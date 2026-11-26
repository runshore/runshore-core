#!/usr/bin/env bash

set -Eeuo pipefail
# Region for this cloud (setup / ADMIN); refuses a cluster DEPLOY into a new region while the old one exists
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_region.sh" azure deploy "${1:-}" || exit 1
# dbplat: deploy identity check
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/deploy_identity_guard.sh"
# Connect the azure CLI from setup / ADMIN first (same as setup and VALIDATE).
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_login.sh" azure --connect-only || true
deploy_identity_check azure block || exit 1
# Terraform state in the cloud account (created on first DEPLOY) + kubectl connected.
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_platform_access.sh" azure --create || exit 1
# dbplat-cloud-owner: refuse if another environment (Mac / Linux / Windows) owns this cloud;
# deploy infrastructure|full claims it (docs/design-decisions/cloud-ownership-guard.md)
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_owner.sh" azure guard deploy "${1:-}" || exit 1

# Azure authentication is established deterministically by
# setup_terraform_env.sh using the Azure CLI. Never allow inherited
# service-principal credentials to override that authentication model.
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

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

cd "${ROOT_DIR}"
export CLOUD_ROOT="${ROOT_DIR}/platform/cloud"
export DATABASE_ROOT="${ROOT_DIR}/db-platform"
export OBSERVABILITY_ROOT="${ROOT_DIR}/observability"
export LOG_ROOT="${ROOT_DIR}/shared/logs"

source "${ROOT_DIR}/shared/env/platform.env"

source "${ROOT_DIR}/platform/lib/provider_context_guard.sh"

LOG_DIR="${LOG_ROOT}/azure"
mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
LOG_FILE="${LOG_DIR}/deploy_platform_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

ACTION="${1:-}"
REQUEST_TIMEOUT="${KUBECTL_REQUEST_TIMEOUT:-10s}"

# Confirmed real gap this session: this orchestrator only supported
# [all|infrastructure|kubernetes] -- no database or observability
# targets at all, unlike orchestrator_aws_deploy.sh which has a full
# set (postgres/mysql/mongodb/pmm/newrelic/splunk/etc). Every
# deploy_* function below reuses the exact same underlying scripts as
# AWS (deploy_postgresql_platform.sh's own CLOUD_PROVIDER branching,
# proven working this session), just pointed at Azure instead.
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
    echo "[INFO] Deploy AKS infrastructure first: $0 kubernetes"
    exit 1
}

default_storageclass() {
    kubectl get storageclass \
        -o jsonpath='{range .items[?(@.metadata.annotations.storageclass\.kubernetes\.io/is-default-class=="true")]}{.metadata.name}{"\n"}{end}' \
        2>/dev/null |
        head -n 1
}

ensure_storage() {
    local storageclass

    echo
    echo "[DEPENDENCY] Storage"

    ensure_kubernetes

    storageclass="$(default_storageclass || true)"

    if [[ -n "${storageclass}" ]]
    then
        echo "[OK] Default StorageClass available: ${storageclass}"
        return 0
    fi

    echo "[INFO] No default StorageClass found"
    echo "[INFO] Converging storage platform"

    bash "${CLOUD_ROOT}/kubernetes/storage/bootstrap/deploy_storage.sh"

    storageclass="$(default_storageclass || true)"

    if [[ -z "${storageclass}" ]]
    then
        echo "[ERROR] No default StorageClass after storage deployment"
        kubectl get storageclass -o wide || true
        exit 1
    fi

    echo "[OK] Storage dependency converged: ${storageclass}"
}

ensure_metrics() {
    echo
    echo "[DEPENDENCY] Metrics Server"

    ensure_kubernetes

    if kubectl get deployment metrics-server \
        -n kube-system \
        >/dev/null 2>&1
    then
        echo "[OK] Metrics Server already deployed"
        return 0
    fi

    echo "[INFO] Metrics Server absent"
    echo "[INFO] Converging Metrics Server"

    bash "${CLOUD_ROOT}/kubernetes/metrics/bootstrap/deploy_metrics_server.sh"

    if ! kubectl get deployment metrics-server \
        -n kube-system \
        >/dev/null 2>&1
    then
        echo "[ERROR] Metrics Server absent after deployment"
        exit 1
    fi

    echo "[OK] Metrics Server dependency converged"
}

deploy_postgres() {
    ensure_storage
    ensure_metrics

    echo
    echo "[PLATFORM] PostgreSQL"

    # dbplat-azure-postgres-deploy: the full PostgreSQL deploy, same as AWS and GCP -- it also creates the Azure
    # backup storage account/container, the database secret, the monitoring user and validates.
    # (Calling only the operator + platform scripts reused a deleted storage account: WAL archiving failed.)
    bash "${DATABASE_ROOT}/postgres/deploy/kubernetes/deploy.sh"
}

deploy_mysql() {
    ensure_storage

    echo
    echo "[PLATFORM] MySQL"

    # full MySQL deploy: secrets, Azure backup storage, operator, cluster
    bash "${DATABASE_ROOT}/mysql/deploy/kubernetes/deploy.sh"
}

deploy_mongodb() {
    ensure_storage

    local deploy_script="${DATABASE_ROOT}/mongodb/deploy/kubernetes/deploy.sh"

    echo
    echo "[PLATFORM] MongoDB"

    if [[ ! -x "${deploy_script}" ]]
    then
        echo "[ERROR] MongoDB deploy script missing or not executable"
        echo "[ERROR] ${deploy_script}"
        exit 1
    fi

    SCOPE="azure" bash "${deploy_script}"
}

deploy_sybase() {
    # dbplat-sybase-local-only: same rule on every cloud (UI greys Sybase out too).
    echo
    echo "[PLATFORM] Sybase"
    echo "[SKIP] Sybase on Azure is available on request (it needs your licensed SAP"
    echo "       image in a private registry on Azure). Included now: Docker and local"
    echo "       Kubernetes. Nothing to deploy on Azure."
    return 0
}

deploy_pmm() {
    ensure_kubernetes

    echo
    echo "[PLATFORM] PMM"

    bash "${OBSERVABILITY_ROOT}/pmm/deploy/kubernetes/deploy_pmm_stack.sh"
}

deploy_newrelic() {
    ensure_kubernetes

    echo
    echo "[PLATFORM] New Relic"

    bash "${OBSERVABILITY_ROOT}/newrelic/deploy/kubernetes/deploy_newrelic_stack.sh"
}

deploy_splunk() {
    ensure_kubernetes

    echo
    echo "[PLATFORM] Splunk"

    bash "${OBSERVABILITY_ROOT}/splunk/deploy/kubernetes/deploy.sh"
}

deploy_full() {
    echo
    echo "=================================================="
    echo " FULL AZURE PLATFORM DEPLOYMENT"
    echo "=================================================="

    ensure_kubernetes
    ensure_storage
    ensure_metrics

    deploy_postgres
    deploy_mysql
    deploy_mongodb
    deploy_sybase

    deploy_pmm
    deploy_newrelic
    deploy_splunk
}

case "${ACTION}" in
    all|infrastructure|kubernetes)
        bash "${ROOT_DIR}/platform/cloud/azure/bootstrap/deploy.sh"
        ;;
    storage)
        ensure_storage
        ;;
    metrics)
        ensure_metrics
        ;;
    postgres)
        deploy_postgres
        ;;
    mysql)
        deploy_mysql
        ;;
    mongodb)
        deploy_mongodb
        ;;
    sybase)
        deploy_sybase
        ;;
    pmm)
        deploy_pmm
        ;;
    newrelic)
        deploy_newrelic
        ;;
    splunk)
        deploy_splunk
        ;;
    full)
        deploy_full
        ;;
    *)
        echo "[ERROR] Unsupported Azure deploy target: ${ACTION}"
        echo "Usage:"
        echo "  $0 all | infrastructure | kubernetes"
        echo "  $0 storage | metrics"
        echo "  $0 postgres | mysql | mongodb | sybase"
        echo "  $0 pmm | newrelic | splunk"
        echo "  $0 full"
        exit 2
        ;;
esac
