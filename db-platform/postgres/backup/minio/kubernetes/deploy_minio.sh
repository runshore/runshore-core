#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

NAMESPACE="postgres"
BUCKET="postgres-backups"
SECRET_NAME="s3-backup-creds"

MINIO_SOURCE_COMMIT="7aac2a2c5b7c882e68c1ce017d8256be2feea27f"
MC_SOURCE_COMMIT="77f82e18b5401a65958f1619df6ebb994634bd88"

MINIO_IMAGE="${MINIO_IMAGE:-cgr.dev/chainguard/minio:latest}"
MC_IMAGE="${MC_IMAGE:-cgr.dev/chainguard/minio-client:latest-dev}"


source "${ROOT_DIR}/scripts/lib/minio_credentials.sh" && dbplat_minio_credentials "${ROOT_DIR}" || exit 1

echo
echo "=================================================="
echo " MINIO DEPLOYMENT (KUBERNETES)"
echo "=================================================="
echo
echo "[INFO] MinIO image         : ${MINIO_IMAGE}"
echo "[INFO] mc image            : ${MC_IMAGE}"
echo

echo "[STEP 1] Ensure images in the local cluster (minikube: docker pull + image load; k3s: crictl pull)"

# shellcheck source=/dev/null
source "${ROOT_DIR}/platform/lib/local_cluster.sh"
local_images_prepare "${MINIO_IMAGE}" "${MC_IMAGE}" || exit 1

echo
echo "[STEP 2] Images ready in $(local_cluster_kind)"

echo
echo "[STEP 3] Deploy MinIO"

sed "s|__MINIO_ROOT_PASSWORD__|${MINIO_ROOT_PASSWORD}|g" "${SCRIPT_DIR}/minio.yaml" | kubectl apply -f -

echo
echo "[STEP 4] Wait for MinIO readiness"

kubectl rollout status deployment/minio \
    -n "${NAMESPACE}" \
    --timeout=120s

echo "[OK] MinIO deployment ready"

echo
echo "[STEP 5] Create backup bucket"

kubectl delete pod mc-bucket-setup \
    -n "${NAMESPACE}" \
    --ignore-not-found=true \
    >/dev/null 2>&1 || true

kubectl run mc-bucket-setup \
    -n "${NAMESPACE}" \
    --restart=Never \
    --image="${MC_IMAGE}" \
    --image-pull-policy=IfNotPresent \
    --command -- \
    /bin/sh -c "
set -e
mc alias set local http://minio:9000 ${MINIO_ROOT_USER} ${MINIO_ROOT_PASSWORD}
mc mb local/${BUCKET} --ignore-existing
mc anonymous set private local/${BUCKET} || true
echo '[OK] Bucket ${BUCKET} ready'
"

if ! kubectl wait \
    -n "${NAMESPACE}" \
    --for=jsonpath='{.status.phase}'=Succeeded \
    pod/mc-bucket-setup \
    --timeout=120s; then

    echo "[ERROR] Bucket setup failed."

    kubectl logs \
        -n "${NAMESPACE}" \
        pod/mc-bucket-setup \
        || true

    kubectl describe pod \
        -n "${NAMESPACE}" \
        mc-bucket-setup \
        || true

    kubectl delete pod \
        -n "${NAMESPACE}" \
        mc-bucket-setup \
        --ignore-not-found=true \
        >/dev/null 2>&1 || true

    exit 1
fi

kubectl logs \
    -n "${NAMESPACE}" \
    pod/mc-bucket-setup

kubectl delete pod \
    -n "${NAMESPACE}" \
    mc-bucket-setup \
    --ignore-not-found=true \
    >/dev/null 2>&1 || true

echo
echo "[STEP 6] Create Kubernetes secret for CNPG backup"

kubectl create secret generic "${SECRET_NAME}" \
    -n "${NAMESPACE}" \
    --from-literal=ACCESS_KEY_ID="${MINIO_ROOT_USER}" \
    --from-literal=ACCESS_SECRET_KEY="${MINIO_ROOT_PASSWORD}" \
    --dry-run=client \
    -o yaml |
    kubectl apply -f -

echo
echo "=================================================="
echo " MINIO READY"
echo "=================================================="
echo "[INFO] Endpoint (in-cluster): http://minio.${NAMESPACE}.svc.cluster.local:9000"
echo "[INFO] Bucket: ${BUCKET}"
echo "[INFO] Secret: ${SECRET_NAME}"
echo "[INFO] MinIO image: ${MINIO_IMAGE}"
echo "[INFO] mc image: ${MC_IMAGE}"
