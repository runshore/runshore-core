#!/usr/bin/env bash
set -Eeuo pipefail
###############################################################################
#
# create_gcp_backup_secret.sh
#
# Purpose:
#   Create or verify the Kubernetes Secret containing the GCP service
#   account key used by CloudNativePG for GCS backups and WAL archiving.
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
echo " PostgreSQL GCS Backup Secret"
echo "=================================================="
command -v kubectl >/dev/null
kubectl get --raw='/readyz' >/dev/null
if [[ -z "${POSTGRES_GCP_KEY_FILE:-}" ]]; then
    echo
    echo "[ERROR] Environment variable 'POSTGRES_GCP_KEY_FILE' is not defined."
    exit 1
fi
if [[ ! -f "${POSTGRES_GCP_KEY_FILE}" ]]; then
    echo
    echo "[ERROR] Key file not found: ${POSTGRES_GCP_KEY_FILE}"
    exit 1
fi
SECRET_NAME="${POSTGRES_BACKUP_SECRET:-gcp-backup-creds}"
kubectl get namespace "${POSTGRES_NAMESPACE}" >/dev/null 2>&1 \
|| kubectl create namespace "${POSTGRES_NAMESPACE}"
# dbplat-gcp-key-check: always written from the current key file, so a new key
# reaches the cluster (an existing secret was kept as it was before).
echo
echo "[INFO] Converging backup secret from the current key file..."
kubectl create secret generic "${SECRET_NAME}" \
    --namespace "${POSTGRES_NAMESPACE}" \
    --from-file=GOOGLE_APPLICATION_CREDENTIALS="${POSTGRES_GCP_KEY_FILE}" \
    --dry-run=client -o yaml | kubectl apply -f -
echo
kubectl get secret "${SECRET_NAME}" \
    -n "${POSTGRES_NAMESPACE}"
echo
echo "[PASS] PostgreSQL GCS backup secret is ready."
