#!/usr/bin/env bash
set -Eeuo pipefail
###############################################################################
#
# create_s3_backup_secret.sh
#
# Purpose:
#   Create or verify the Kubernetes Secret containing S3 credentials used by
#   CloudNativePG for backups and WAL archiving.
#
# Confirmed live this session: this used to require AWS_ACCESS_KEY_ID /
# AWS_SECRET_ACCESS_KEY directly -- but kubectl's own EKS auth plugin
# ALSO reads those exact variable names for cluster authentication. Even
# scoping them to just this one child process wasn't enough, because
# this script's OWN first step (kubectl get --raw='/readyz') runs
# inside that same scoped environment and picked up the narrow,
# S3-only postgres-backup-svc credentials instead of the real AWS
# identity, failing with "Unauthorized". Renamed to POSTGRES_S3_* here
# so there's no name collision with AWS's standard credential env vars
# at all -- kubectl's own auth is never affected by anything this
# script does.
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
echo " PostgreSQL S3 Backup Secret"
echo "=================================================="
###############################################################################
# Validation
###############################################################################
command -v kubectl >/dev/null
kubectl get --raw='/readyz' >/dev/null
###############################################################################
# Required Environment Variables
###############################################################################
required=(
    POSTGRES_S3_ACCESS_KEY_ID
    POSTGRES_S3_SECRET_ACCESS_KEY
)
for var in "${required[@]}"; do
    if [[ -z "${!var:-}" ]]; then
        echo
        echo "[ERROR] Environment variable '${var}' is not defined."
        exit 1
    fi
done
###############################################################################
# Configuration
###############################################################################
SECRET_NAME="${POSTGRES_BACKUP_SECRET:-s3-backup-creds}"
###############################################################################
# Namespace
###############################################################################
kubectl get namespace "${POSTGRES_NAMESPACE}" >/dev/null 2>&1 \
|| kubectl create namespace "${POSTGRES_NAMESPACE}"
###############################################################################
# Secret
###############################################################################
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
        --from-literal=ACCESS_KEY_ID="${POSTGRES_S3_ACCESS_KEY_ID}" \
        --from-literal=ACCESS_SECRET_KEY="${POSTGRES_S3_SECRET_ACCESS_KEY}"
fi
###############################################################################
# Evidence
###############################################################################
echo
kubectl get secret "${SECRET_NAME}" \
    -n "${POSTGRES_NAMESPACE}"
echo
echo "[PASS] PostgreSQL S3 backup secret is ready."
