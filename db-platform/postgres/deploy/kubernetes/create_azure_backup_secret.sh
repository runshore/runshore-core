#!/usr/bin/env bash
set -Eeuo pipefail
###############################################################################
#
# create_azure_backup_secret.sh
#
# Purpose:
#   Create or verify the Kubernetes Secret containing Azure Blob Storage
#   credentials used by CloudNativePG for backups and WAL archiving.
#
# Mirrors create_s3_backup_secret.sh's structure and the same variable-
# naming discipline (POSTGRES_AZURE_* rather than any name that might
# collide with a standard Azure CLI auth env var, same reasoning as the
# AWS/kubectl-auth collision confirmed and fixed this session).
#
###############################################################################
SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"
ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"
cd "${ROOT_DIR}"
source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"
echo
echo "=================================================="
echo " PostgreSQL Azure Blob Backup Secret"
echo "=================================================="
command -v kubectl >/dev/null
kubectl get --raw='/readyz' >/dev/null
required=(
    POSTGRES_AZURE_STORAGE_ACCOUNT
    POSTGRES_AZURE_STORAGE_KEY
)
for var in "${required[@]}"; do
    if [[ -z "${!var:-}" ]]; then
        echo
        echo "[ERROR] Environment variable '${var}' is not defined."
        exit 1
    fi
done
SECRET_NAME="${POSTGRES_BACKUP_SECRET:-azure-backup-creds}"
kubectl get namespace "${POSTGRES_NAMESPACE}" >/dev/null 2>&1 \
|| kubectl create namespace "${POSTGRES_NAMESPACE}"
if kubectl get secret "${SECRET_NAME}" \
    -n "${POSTGRES_NAMESPACE}" >/dev/null 2>&1
then
    echo
    echo "[INFO] Backup secret already exists."
else
    echo
    echo "[INFO] Creating backup secret..."
    kubectl create secret generic "${SECRET_NAME}" \
        --namespace "${POSTGRES_NAMESPACE}" \
        --from-literal=STORAGE_ACCOUNT="${POSTGRES_AZURE_STORAGE_ACCOUNT}" \
        --from-literal=STORAGE_KEY="${POSTGRES_AZURE_STORAGE_KEY}"
fi
echo
kubectl get secret "${SECRET_NAME}" \
    -n "${POSTGRES_NAMESPACE}"
echo
echo "[PASS] PostgreSQL Azure Blob backup secret is ready."
