#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="${HOME}/platform-orchestration-next"

source "${ROOT_DIR}/shared/secrets/runtime/secrets.env"

NAMESPACE="database"
SECRET_NAME="pxc-backup-s3"

echo "=========================================="
echo "CREATE PXC S3 BACKUP SECRET"
echo "=========================================="

echo
echo "[STEP 1] Validate credentials"

if [[ -z "${AWS_ACCESS_KEY_ID}" ]]
then
    echo "[ERROR] AWS_ACCESS_KEY_ID missing"
    exit 1
fi

if [[ -z "${AWS_SECRET_ACCESS_KEY}" ]]
then
    echo "[ERROR] AWS_SECRET_ACCESS_KEY missing"
    exit 1
fi

echo
echo "[STEP 2] Remove existing secret"

kubectl delete secret "${SECRET_NAME}" \
-n "${NAMESPACE}" \
--ignore-not-found=true

echo
echo "[STEP 3] Create secret"

kubectl create secret generic "${SECRET_NAME}" \
-n "${NAMESPACE}" \
--from-literal=AWS_ACCESS_KEY_ID="${AWS_ACCESS_KEY_ID}" \
--from-literal=AWS_SECRET_ACCESS_KEY="${AWS_SECRET_ACCESS_KEY}"

echo
echo "[STEP 4] Validate secret"

kubectl get secret "${SECRET_NAME}" -n "${NAMESPACE}"

echo
echo "[OK] Secret created"
