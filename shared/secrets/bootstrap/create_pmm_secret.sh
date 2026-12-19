#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="${HOME}/platform-orchestration-next"

source "${ROOT_DIR}/shared/secrets/runtime/secrets.env"

NAMESPACE="database"
SECRET_NAME="pmm-secret"

echo "=========================================="
echo "CREATE PMM SECRET"
echo "=========================================="

echo
echo "[STEP 1] Validate credentials"

if [[ -z "${PMM_SERVER_USER}" ]]
then
    echo "[ERROR] PMM_SERVER_USER missing"
    exit 1
fi

if [[ -z "${PMM_SERVER_PASSWORD}" ]]
then
    echo "[ERROR] PMM_SERVER_PASSWORD missing"
    exit 1
fi

echo
echo "[STEP 2] Remove existing secret"

kubectl delete secret "${SECRET_NAME}" \
-n "${NAMESPACE}" \
--ignore-not-found=true

echo
echo "[STEP 3] Create PMM secret"

kubectl create secret generic "${SECRET_NAME}" \
-n "${NAMESPACE}" \
--from-literal=username="${PMM_SERVER_USER}" \
--from-literal=password="${PMM_SERVER_PASSWORD}" \
--from-literal=pmmserverkey="${PMM_SERVER_KEY}"

echo
echo "[STEP 4] Validate PMM secret"

kubectl get secret "${SECRET_NAME}" -n "${NAMESPACE}"

echo
echo "[OK] PMM secret created"
