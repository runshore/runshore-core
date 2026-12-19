#!/usr/bin/env bash

set -Eeuo pipefail
# Region for this cloud (setup / ADMIN); refuses a cluster DEPLOY into a new region while the old one exists
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_region.sh" aws deploy "${1:-}" || exit 1
# dbplat: deploy identity check
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/deploy_identity_guard.sh"
# Connect the aws CLI from setup / ADMIN first (same as setup and VALIDATE).
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_login.sh" aws --connect-only || true
deploy_identity_check aws block || exit 1
# Terraform state in the cloud account (created on first DEPLOY) + kubectl connected.
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_platform_access.sh" aws --create || exit 1
# dbplat-cloud-owner: refuse if another environment (Mac / Linux / Windows) owns this cloud;
# deploy infrastructure|full claims it (docs/design-decisions/cloud-ownership-guard.md)
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_owner.sh" aws guard deploy "${1:-}" || exit 1

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

cd "${ROOT_DIR}"
export CLOUD_ROOT="${ROOT_DIR}/platform/cloud"
export DATABASE_ROOT="${ROOT_DIR}/db-platform"
export OBSERVABILITY_ROOT="${ROOT_DIR}/observability"
export LOG_ROOT="${ROOT_DIR}/shared/logs"
export RUNTIME_ROOT="${ROOT_DIR}/runtime"
export SCOPE="aws"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/platform/lib/provider_context_guard.sh"

# Provider identity is owned by this orchestrator.
export CLOUD_PROVIDER=aws
export PLATFORM_TYPE=eks

export AWS_EXPECTED_CLUSTER="${AWS_EXPECTED_CLUSTER:-database-assessment-platform-eks}"

LOG_DIR="${LOG_ROOT}/platform"
mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
LOG_FILE="${LOG_DIR}/deploy_platform_${TIMESTAMP}.log"

# (removed internal tee redirect -- caused a race with Go's RunScriptAsync log capture on fast-exiting scripts)

ACTION="${1:-}"
REQUEST_TIMEOUT="${KUBECTL_REQUEST_TIMEOUT:-10s}"

run_infrastructure() {
    case "${PLATFORM_TYPE}" in
        eks)
            echo "[INFO] EKS infrastructure is owned by the EKS lifecycle"
            bash "${CLOUD_ROOT}/aws/eks/bootstrap/deploy_eks.sh"
            ;;
        kubeadm)
            bash "${CLOUD_ROOT}/aws/bootstrap/deploy_infrastructure.sh"
            ;;
        *)
            echo "[ERROR] Unsupported PLATFORM_TYPE=${PLATFORM_TYPE}"
            exit 1
            ;;
    esac
}

run_kubernetes() {
    case "${PLATFORM_TYPE}" in
        eks)
            bash "${CLOUD_ROOT}/aws/eks/bootstrap/deploy_eks.sh"
            ;;
        kubeadm)
            bash "${CLOUD_ROOT}/kubernetes/bootstrap/deploy_kubernetes.sh"
            ;;
        *)
            echo "[ERROR] Unsupported PLATFORM_TYPE=${PLATFORM_TYPE}"
            exit 1
            ;;
    esac
}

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
    else
        echo "[INFO] Kubernetes unavailable"
        echo "[INFO] Converging Kubernetes platform"

        run_kubernetes

        if ! kubernetes_available
        then
            echo "[ERROR] Kubernetes API unavailable after deployment"
            exit 1
        fi

        echo "[OK] Kubernetes dependency converged"
    fi

    provider_context_guard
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

    bash "${DATABASE_ROOT}/postgres/deploy/kubernetes/deploy.sh"
}

deploy_mysql() {
    ensure_storage

    echo
    echo "[PLATFORM] MySQL"

    bash "${DATABASE_ROOT}/mysql/deploy/kubernetes/deploy_operator.sh"
    bash "${DATABASE_ROOT}/mysql/deploy/kubernetes/deploy_cluster.sh"
}

deploy_mongodb() {
    # local deploy_script

    ensure_storage

    deploy_script="${DATABASE_ROOT}/mongodb/deploy/kubernetes/deploy.sh"

    echo
    echo "[PLATFORM] MongoDB"

    if [[ ! -x "${deploy_script}" ]]
    then
        echo "[ERROR] MongoDB deploy script missing or not executable"
        echo "[ERROR] ${deploy_script}"
        exit 1
    fi

    bash "${deploy_script}"
}

deploy_sybase() {
    # dbplat-sybase-local-only: same rule on every cloud (UI greys Sybase out too).
    echo
    echo "[PLATFORM] Sybase"
    echo "[SKIP] Sybase on AWS is available on request (it needs your licensed SAP"
    echo "       image in a private registry on AWS). Included now: Docker and local"
    echo "       Kubernetes. Nothing to deploy on AWS."
    return 0
}

case "${ACTION}" in
    infrastructure)
        run_infrastructure
        ;;

    kubernetes)
        run_kubernetes
        provider_context_guard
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
        ensure_kubernetes
        bash "${OBSERVABILITY_ROOT}/pmm/deploy/kubernetes/deploy_pmm_stack.sh"
        ;;

    newrelic)
        ensure_kubernetes
        bash "${OBSERVABILITY_ROOT}/newrelic/deploy/kubernetes/deploy_newrelic_stack.sh"
        ;;

    splunk)
        ensure_kubernetes
        bash "${OBSERVABILITY_ROOT}/splunk/deploy/kubernetes/deploy.sh"
        ;;

    full)
        echo
        echo "=================================================="
        echo " FULL PLATFORM DEPLOYMENT"
        echo " PLATFORM_TYPE=${PLATFORM_TYPE}"
        echo "=================================================="

        ensure_kubernetes
        ensure_storage
        ensure_metrics

        deploy_postgres
        deploy_mysql
        deploy_mongodb
        deploy_sybase

        bash "${0}" pmm
        bash "${0}" newrelic
        bash "${0}" splunk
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
