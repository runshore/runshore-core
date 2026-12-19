#!/usr/bin/env bash

set -Eeuo pipefail
# Region for this cloud (setup / ADMIN); refuses a cluster DEPLOY into a new region while the old one exists
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_region.sh" gcp deploy "${1:-}" || exit 1
# dbplat: deploy identity check
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/deploy_identity_guard.sh"
# Connect the gcp CLI from setup / ADMIN first (same as setup and VALIDATE).
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_login.sh" gcp --connect-only || true
deploy_identity_check gcp block || exit 1
# Terraform state in the cloud account (created on first DEPLOY) + kubectl connected.
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_platform_access.sh" gcp --create || exit 1
# dbplat-cloud-owner: refuse if another environment (Mac / Linux / Windows) owns this cloud;
# deploy infrastructure|full claims it (docs/design-decisions/cloud-ownership-guard.md)
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_owner.sh" gcp guard deploy "${1:-}" || exit 1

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

LOG_DIR="${LOG_ROOT}/gcp"
mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
LOG_FILE="${LOG_DIR}/deploy_platform_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

ACTION="${1:-}"
REQUEST_TIMEOUT="${KUBECTL_REQUEST_TIMEOUT:-10s}"

export CLOUD_PROVIDER=gcp
export SCOPE="gcp"   # dbplat-cloud-scope: same as AWS -- every database/workload script it runs targets gcp, never local minikube
export PLATFORM_TYPE=gke
export GCP_EXPECTED_CLUSTER="${GCP_EXPECTED_CLUSTER:-database-assessment-platform-gke}"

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

    echo "[INFO] Kubernetes unavailable"
    echo "[INFO] Converging GKE infrastructure"

    bash "${CLOUD_ROOT}/gcp/bootstrap/deploy.sh"

    if ! kubernetes_available
    then
        echo "[ERROR] Kubernetes API unavailable after GKE deployment"
        exit 1
    fi

    echo "[OK] Kubernetes dependency converged"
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

    echo "[OK] Storage dependency converged (validated by deploy_storage.sh)"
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

    bash "${DATABASE_ROOT}/postgres/deploy/kubernetes/deploy.sh"
}

deploy_mysql() {
    ensure_storage

    echo
    echo "[PLATFORM] MySQL"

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

    SCOPE="gcp" bash "${deploy_script}"
}

deploy_sybase() {
    # dbplat-sybase-local-only: same rule on every cloud (UI greys Sybase out too).
    echo
    echo "[PLATFORM] Sybase"
    echo "[SKIP] Sybase on GCP is available on request (it needs your licensed SAP"
    echo "       image in a private registry on GCP). Included now: Docker and local"
    echo "       Kubernetes. Nothing to deploy on GCP."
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
    echo " FULL GCP PLATFORM DEPLOYMENT"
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

    infrastructure)
        bash "${CLOUD_ROOT}/gcp/bootstrap/deploy.sh"
        ;;

    kubernetes)
        bash "${CLOUD_ROOT}/gcp/bootstrap/deploy.sh"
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

    all)
        deploy_full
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
