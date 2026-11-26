#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MongoDB MinIO Kubernetes Deployment
#
# Purpose:
#   Provide in-cluster MinIO for MongoDB/PSMDB backup storage when running
#   the local Kubernetes scope on Minikube.
#
# Properties:
#   - Idempotent
#   - Uses the same pinned local MinIO builds as the MySQL platform
#   - Never depends on an external MinIO image registry
#   - Loads images into Minikube explicitly
#   - Creates the MongoDB backup bucket
#   - Creates mongodb-backup-s3-creds
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env" 2>/dev/null || true
source "${ROOT_DIR}/db-platform/mongodb/shared/env/mongodb.env"

###############################################################################
# Configuration
###############################################################################

NAMESPACE="${MONGODB_NAMESPACE:-mongodb}"

MINIO_SOURCE_COMMIT="7aac2a2c5b7c882e68c1ce017d8256be2feea27f"
MC_SOURCE_COMMIT="77f82e18b5401a65958f1619df6ebb994634bd88"

HOST_MINIO_IMAGE="cgr.dev/chainguard/minio:latest"
HOST_MC_IMAGE="cgr.dev/chainguard/minio-client:latest-dev"

MINIO_IMAGE="${MINIO_IMAGE:-cgr.dev/chainguard/minio:latest}"
MC_IMAGE="${MC_IMAGE:-cgr.dev/chainguard/minio-client:latest-dev}"


source "${ROOT_DIR}/scripts/lib/minio_credentials.sh" && dbplat_minio_credentials "${ROOT_DIR}" || exit 1

MINIO_ENDPOINT="${MINIO_ENDPOINT:-http://minio:9000}"
MINIO_BUCKET="${MINIO_BUCKET:-mongodb-backups}"

IMAGE_PULL_POLICY="IfNotPresent"

MANIFEST="${SCRIPT_DIR}/minio.yaml"

BUCKET_SETUP_POD="mc-bucket-setup"

MINIO_READY_TIMEOUT="${MINIO_READY_TIMEOUT:-180}"
BUCKET_SETUP_TIMEOUT="${BUCKET_SETUP_TIMEOUT:-180}"

###############################################################################
# Logging
###############################################################################

echo
echo "=================================================="
echo " MINIO DEPLOYMENT (KUBERNETES)"
echo "=================================================="
echo
echo "[INFO] Namespace            : ${NAMESPACE}"
echo "[INFO] MinIO image          : ${MINIO_IMAGE}"
echo "[INFO] mc image             : ${MC_IMAGE}"
echo "[INFO] Bucket               : ${MINIO_BUCKET}"
echo

###############################################################################
# Prerequisites
###############################################################################

command -v docker >/dev/null 2>&1 || {
    echo "[ERROR] docker is required"
    exit 1
}

command -v kubectl >/dev/null 2>&1 || {
    echo "[ERROR] kubectl is required"
    exit 1
}

command -v minikube >/dev/null 2>&1 || {
    echo "[ERROR] minikube is required for the Kubernetes local MinIO path"
    exit 1
}

###############################################################################
# Namespace
###############################################################################

echo "[STEP 1] Validate namespace"

kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1 || \
    kubectl create namespace "${NAMESPACE}"

NAMESPACE_PHASE="$(
    kubectl get namespace "${NAMESPACE}" \
        -o jsonpath='{.status.phase}'
)"

if [[ "${NAMESPACE_PHASE}" != "Active" ]]; then
    echo "[ERROR] Namespace ${NAMESPACE} is not Active"
    echo "[ERROR] Current phase: ${NAMESPACE_PHASE}"
    exit 1
fi

echo "[OK] Namespace ${NAMESPACE} is Active"

###############################################################################
# Host Docker images
###############[I################################################################

echo
echo "[STEP 2] Validate local MinIO images"

ensure_canonical_image() {
    local source_image="$1"
    local canonical_image="$2"

    if docker image inspect "${canonical_image}" >/dev/null 2>&1; then
        echo "[OK] Docker image exists: ${canonical_image}"
        return 0
    fi

    if docker pull -q "${canonical_image}" >/dev/null 2>&1; then
        echo "[OK] Docker image pulled: ${canonical_image}"
        return 0
    fi

    if docker image inspect "${source_image}" >/dev/null 2>&1; then
        echo "[INFO] Tagging ${source_image}"
        echo "       -> ${canonical_image}"

        docker tag \
            "${source_image}" \
            "${canonical_image}"

        echo "[OK] Canonical image created: ${canonical_image}"
        return 0
    fi

    echo "[ERROR] Required local image is missing:"
    echo "        ${source_image}"
    echo
    echo "[ERROR] Build the MinIO image before running this deployment."
    exit 1
}

ensure_canonical_image \
    "${HOST_MINIO_IMAGE}" \
    "${MINIO_IMAGE}"

ensure_canonical_image \
    "${HOST_MC_IMAGE}" \
    "${MC_IMAGE}"

###############################################################################
# Minikube image loading
###############################################################################

echo
echo "[STEP 3] Load local images into Minikube"

minikube image load "${MINIO_IMAGE}"
minikube image load "${MC_IMAGE}"

echo "[OK] Images loaded into Minikube"

###############################################################################
# MinIO deployment
###############################################################################

echo
echo "[STEP 4] Deploy MinIO"

sed "s|__MINIO_ROOT_PASSWORD__|${MINIO_ROOT_PASSWORD}|g" "${MANIFEST}" | kubectl apply \
    -n "${NAMESPACE}" \
    -f -

echo "[OK] MinIO resources applied"

###############################################################################
# MinIO readiness
###############################################################################

echo
echo "[STEP 5] Wait for MinIO readiness"

if ! kubectl rollout status \
    deployment/minio \
    -n "${NAMESPACE}" \
    --timeout="${MINIO_READY_TIMEOUT}s"
then
    echo
    echo "[ERROR] MinIO deployment did not become ready"
    echo
    kubectl get pods -n "${NAMESPACE}" -l app=minio -o wide || true
    echo
    kubectl describe pods -n "${NAMESPACE}" -l app=minio || true
    echo
    kubectl logs -n "${NAMESPACE}" \
        deployment/minio \
        --all-containers=true \
        --tail=200 \
        2>/dev/null || true
    exit 1
fi

echo "[OK] MinIO deployment ready"

###############################################################################
# Bucket setup
###############################################################################

echo
echo "[STEP 6] Create backup bucket"

kubectl delete pod \
    "${BUCKET_SETUP_POD}" \
    -n "${NAMESPACE}" \
    --ignore-not-found=true \
    >/dev/null 2>&1 || true

kubectl run "${BUCKET_SETUP_POD}" \
    -n "${NAMESPACE}" \
    --restart=Never \
    --image="${MC_IMAGE}" \
    --image-pull-policy="${IMAGE_PULL_POLICY}" \
    --env="MINIO_ENDPOINT=${MINIO_ENDPOINT}" \
    --env="MINIO_ROOT_USER=${MINIO_ROOT_USER}" \
    --env="MINIO_ROOT_PASSWORD=${MINIO_ROOT_PASSWORD}" \
    --env="MINIO_BUCKET=${MINIO_BUCKET}" \
    --command \
    -- /bin/sh -c '
        set -eu

        mc alias set local \
            "${MINIO_ENDPOINT}" \
            "${MINIO_ROOT_USER}" \
            "${MINIO_ROOT_PASSWORD}"

        mc mb --ignore-existing "local/${MINIO_BUCKET}"

        mc ls local
    '

echo "[INFO] Waiting for bucket setup pod to complete"

START_TIME="$(date +%s)"

while true; do
    PHASE="$(
        kubectl get pod "${BUCKET_SETUP_POD}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.status.phase}' \
            2>/dev/null || true
    )"

    case "${PHASE}" in
        Succeeded)
            echo "[OK] Bucket setup completed"
            break
            ;;

        Failed)
            echo "[ERROR] Bucket setup pod failed"
            echo
            kubectl logs \
                "${BUCKET_SETUP_POD}" \
                -n "${NAMESPACE}" \
                2>/dev/null || true
            exit 1
            ;;

        Pending|Running|"")
            if (( "$(date +%s)" - START_TIME >= BUCKET_SETUP_TIMEOUT )); then
                echo "[ERROR] Bucket setup timed out"
                echo
                kubectl get pod \
                    "${BUCKET_SETUP_POD}" \
                    -n "${NAMESPACE}" \
                    -o wide || true
                echo
                kubectl describe pod \
                    "${BUCKET_SETUP_POD}" \
                    -n "${NAMESPACE}" || true
                echo
                kubectl logs \
                    "${BUCKET_SETUP_POD}" \
                    -n "${NAMESPACE}" \
                    2>/dev/null || true
                exit 1
            fi

            sleep 2
            ;;

        *)
            echo "[ERROR] Unexpected bucket setup pod phase: ${PHASE}"
            exit 1
            ;;
    esac
done

kubectl logs \
    "${BUCKET_SETUP_POD}" \
    -n "${NAMESPACE}" \
    2>/dev/null || true

kubectl delete pod \
    "${BUCKET_SETUP_POD}" \
    -n "${NAMESPACE}" \
    --ignore-not-found=true \
    >/dev/null 2>&1 || true

echo "[OK] Bucket setup pod removed"

###############################################################################
# MongoDB backup credentials
###############################################################################

echo
echo "[STEP 7] Create Kubernetes secret for MongoDB backup"

kubectl create secret generic mongodb-backup-s3-creds \
    --namespace "${NAMESPACE}" \
    --from-literal=AWS_ACCESS_KEY_ID="${MINIO_ROOT_USER}" \
    --from-literal=AWS_SECRET_ACCESS_KEY="${MINIO_ROOT_PASSWORD}" \
    --dry-run=client \
    -o yaml |
    kubectl apply -f -

echo "[OK] Secret mongodb-backup-s3-creds ready"

###############################################################################
# Final validation
###############################################################################

echo
echo "=================================================="
echo " MINIO READY"
echo "=================================================="
echo
echo "[INFO] Endpoint (in-cluster): http://minio.${NAMESPACE}.svc.cluster.local:9000"
echo "[INFO] Bucket: ${MINIO_BUCKET}"
echo "[INFO] Secret: mongodb-backup-s3-creds"
echo "[INFO] MinIO image: ${MINIO_IMAGE}"
echo "[INFO] mc image: ${MC_IMAGE}"
echo
