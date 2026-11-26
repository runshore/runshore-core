#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/tools/lib/provider_context_guard.sh"

export CLOUD_PROVIDER=aws
export PLATFORM_TYPE=eks

export AWS_EXPECTED_CLUSTER="${AWS_EXPECTED_CLUSTER:-database-assessment-platform-eks}"
export LOG_ROOT="${ROOT_DIR}/shared/logs"
export RUNTIME_ROOT="${ROOT_DIR}/runtime"
export SCOPE="aws"
export CLOUD_ROOT="${ROOT_DIR}/platform/cloud"
export DATABASE_ROOT="${ROOT_DIR}/db-platform"
export OBSERVABILITY_ROOT="${ROOT_DIR}/observability"

LOG_DIR="${LOG_ROOT}/platform"
mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
LOG_FILE="${LOG_DIR}/destroy_platform_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

ACTION="${1:-}"
REQUEST_TIMEOUT="${KUBECTL_REQUEST_TIMEOUT:-10s}"

kubernetes_available() {
    command -v kubectl >/dev/null 2>&1 || return 1

    kubectl get --raw='/readyz' \
        --request-timeout="${REQUEST_TIMEOUT}" \
        >/dev/null 2>&1
}

ensure_kubernetes() {
    echo
    echo "[DEPENDENCY] Kubernetes"

    if ! kubernetes_available
    then
        echo "[ERROR] Kubernetes API unavailable"
        exit 1
    fi

    echo "[OK] Kubernetes API reachable"

    provider_context_guard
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

# -----------------------------------------------------------------------------
# EKS teardown with orphan cleanup.
# Kubernetes creates AWS load balancers (Service type=LoadBalancer) and EBS
# volumes (PVCs) that deleting the cluster does NOT remove. Every EKS deletion
# path goes through destroy_eks_cluster so nothing is left billing.
# -----------------------------------------------------------------------------
run_eks_orphan_cleanup() {
    bash "${CLOUD_ROOT}/aws/destroy/cleanup_eks_orphans.sh" \
        --cluster "${AWS_EXPECTED_CLUSTER}" \
        --region "${AWS_REGION:-eu-west-2}" \
        --phase "$1" --apply
}

destroy_eks_cluster() {
    echo
    echo "[DEPENDENCY] Release Kubernetes-created AWS resources"
    run_eks_orphan_cleanup pre ||
        echo "[WARN] Pre-destroy cleanup reported failures; post-destroy sweep will retry"

    bash "${CLOUD_ROOT}/aws/eks/bootstrap/destroy_eks.sh"

    echo
    echo "[VERIFY] Sweep AWS for resources still tagged to ${AWS_EXPECTED_CLUSTER}"
    if ! run_eks_orphan_cleanup post
    then
        echo "[ERROR] AWS resources tagged to ${AWS_EXPECTED_CLUSTER} remain and may still be billing"
        exit 1
    fi
}

run_infrastructure() {
    case "${PLATFORM_TYPE}" in
        eks)
            echo "[INFO] EKS infrastructure is owned by the EKS lifecycle"
            destroy_eks_cluster
            ;;

        kubeadm)
            bash "${CLOUD_ROOT}/aws/bootstrap/destroy_infrastructure.sh"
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
            destroy_eks_cluster
            ;;

        kubeadm)
            bash "${CLOUD_ROOT}/kubernetes/bootstrap/destroy_kubernetes.sh"
            ;;

        *)
            echo "[ERROR] Unsupported PLATFORM_TYPE=${PLATFORM_TYPE}"
            exit 1
            ;;
    esac
}

destroy_storage() {
    ensure_kubernetes

    echo
    echo "[DEPENDENCY] Storage"

    case "${PLATFORM_TYPE}" in
        eks)
            # Release LoadBalancers/PVC volumes BEFORE the EBS CSI driver is removed.
            run_eks_orphan_cleanup pre ||
                echo "[WARN] Pre-storage cleanup reported failures; post-destroy sweep will retry"

            if kubectl get storageclass gp3 >/dev/null 2>&1
            then
                kubectl delete storageclass gp3 \
                    --ignore-not-found=true
            else
                echo "[OK] gp3 StorageClass already absent"
            fi

            if command -v helm >/dev/null 2>&1 &&
               helm status aws-ebs-csi-driver \
                   -n kube-system \
                   >/dev/null 2>&1
            then
                echo "[INFO] Removing AWS EBS CSI driver"

                helm uninstall aws-ebs-csi-driver \
                    -n kube-system \
                    --wait \
                    --timeout 5m
            else
                echo "[OK] AWS EBS CSI release already absent"
            fi
            ;;

        *)
            echo "[INFO] No AWS EBS CSI lifecycle for PLATFORM_TYPE=${PLATFORM_TYPE}"
            ;;
    esac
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
    echo
    echo "[PLATFORM] Sybase"
    echo "[NOT IMPLEMENTED] Sybase has no AWS/EKS deployment implementation."
    echo "[NOT IMPLEMENTED] The only existing Sybase destroy path"
    echo "[NOT IMPLEMENTED] (db-platform/sybase/deploy/vm/destroy.sh) stops a"
    echo "[NOT IMPLEMENTED] local UTM virtual machine and has no meaning under"
    echo "[NOT IMPLEMENTED] this AWS orchestrator -- skipping rather than"
    echo "[NOT IMPLEMENTED] silently attempting to stop a local VM that has no"
    echo "[NOT IMPLEMENTED] relationship to this cloud environment."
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

destroy_cloudwatch() {
    ensure_kubernetes

    run_destroy_script \
        "CloudWatch" \
        "${OBSERVABILITY_ROOT}/cloudwatch/deploy/kubernetes/destroy.sh"
}

destroy_full() {
    echo
    echo "=================================================="
    echo " FULL PLATFORM DESTRUCTION"
    echo " PLATFORM_TYPE=${PLATFORM_TYPE}"
    echo "=================================================="

    ensure_kubernetes

    destroy_postgres
    destroy_mysql
    destroy_mongodb
    destroy_sybase

    destroy_pmm
    destroy_newrelic
    destroy_splunk
    destroy_cloudwatch

    destroy_metrics
    destroy_storage

    run_kubernetes
}

case "${ACTION}" in
    infrastructure)
        run_infrastructure
        ;;

    kubernetes)
        # No cluster => nothing to destroy and no kubectl context to guard;
        # still sweep AWS for resources Kubernetes left behind (they bill).
        if eks_check="$(aws eks describe-cluster \
                --region "${AWS_REGION:-eu-west-2}" \
                --name "${AWS_EXPECTED_CLUSTER}" 2>&1)"
        then
            provider_context_guard
            run_kubernetes
        elif echo "${eks_check}" | grep -q 'ResourceNotFoundException'
        then
            echo "[INFO] EKS cluster ${AWS_EXPECTED_CLUSTER} does not exist -- nothing to destroy"
            echo "[VERIFY] Sweep AWS for resources still tagged to ${AWS_EXPECTED_CLUSTER}"
            run_eks_orphan_cleanup post
        else
            echo "[ERROR] Unable to query EKS cluster ${AWS_EXPECTED_CLUSTER}:"
            echo "${eks_check}"
            exit 1
        fi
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

    cloudwatch)
        destroy_cloudwatch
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
        echo "  $0 cloudwatch"
        echo "  $0 full"
        exit 1
        ;;
esac
