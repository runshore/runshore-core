#!/usr/bin/env bash
set -Eeuo pipefail

###############################################################################
#
# create_postgresql_secret.sh
#
# Purpose:
#   Ensure the PostgreSQL application secret exists.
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
echo " PostgreSQL Application Secret"
echo "=================================================="

###############################################################################
# Validation
###############################################################################

command -v kubectl >/dev/null

kubectl get --raw='/readyz' >/dev/null

###############################################################################
# Configuration
###############################################################################

SECRET_NAME="${POSTGRES_APP_SECRET:-postgres-app-secret}"

DB_NAME="${POSTGRES_DATABASE:-appdb}"
DB_USER="${POSTGRES_OWNER:-appuser}"
DB_PASSWORD="${POSTGRES_OWNER_PASSWORD:-appuser}"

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
    echo "[INFO] Secret already exists."

else

    echo
    echo "[INFO] Creating application secret..."

    kubectl create secret generic "${SECRET_NAME}" \
        --namespace "${POSTGRES_NAMESPACE}" \
        --from-literal=username="${DB_USER}" \
        --from-literal=password="${DB_PASSWORD}" \
        --from-literal=database="${DB_NAME}"

fi

###############################################################################
# Evidence
###############################################################################

echo
kubectl get secret "${SECRET_NAME}" \
    -n "${POSTGRES_NAMESPACE}"

echo
echo "[PASS] PostgreSQL application secret is ready."
