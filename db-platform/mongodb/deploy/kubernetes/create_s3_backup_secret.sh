#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
cd "${ROOT_DIR}"
source "${ROOT_DIR}/shared/env/mongodb.env"
SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/mongodb_secrets.env"
NAMESPACE="${MONGODB_NAMESPACE:-mongodb}"
SECRET_NAME="mongodb-backup-s3-creds"
echo "=========================================="
echo " CREATE MONGODB S3 BACKUP SECRET"
echo "=========================================="
echo
echo "[STEP 1] Validate secrets file"
if [[ ! -f "${SECRETS_ENV}" ]]
then
    echo "[ERROR] Missing secrets file:"
    echo "        ${SECRETS_ENV}"
    exit 1
fi
source "${SECRETS_ENV}"
echo
echo "[STEP 2] Validate AWS credentials"
if [[ -z "${AWS_ACCESS_KEY_ID:-}" ]]
then
    echo "[ERROR] AWS_ACCESS_KEY_ID missing"
    exit 1
fi
if [[ -z "${AWS_SECRET_ACCESS_KEY:-}" ]]
then
    echo "[ERROR] AWS_SECRET_ACCESS_KEY missing"
    exit 1
fi
echo
echo "[STEP 3] Remove existing secret"
kubectl delete secret "${SECRET_NAME}" \
-n "${NAMESPACE}" \
--ignore-not-found=true
echo
echo "[STEP 4] Create S3 backup secret"
# Percona's operator expects these exact key names on the secret
# referenced by spec.backup.storages.<name>.s3.credentialsSecret.
kubectl create secret generic "${SECRET_NAME}" \
-n "${NAMESPACE}" \
--from-literal=AWS_ACCESS_KEY_ID="${AWS_ACCESS_KEY_ID}" \
--from-literal=AWS_SECRET_ACCESS_KEY="${AWS_SECRET_ACCESS_KEY}"
echo
echo "[STEP 5] Validate secret"
kubectl get secret "${SECRET_NAME}" \
-n "${NAMESPACE}"
echo
echo "[OK] MongoDB S3 backup secret created"
