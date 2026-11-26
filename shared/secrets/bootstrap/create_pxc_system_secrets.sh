#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Configuration
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

SECRETS_FILE="${ROOT_DIR}/shared/secrets/runtime/secrets.env"
MYSQL_NAMESPACE="mysql"

###############################################################################
# Banner
###############################################################################

echo
echo "=========================================="
echo "CREATE / UPDATE PXC SYSTEM SECRETS"
echo "=========================================="

###############################################################################
# Step 1 - Validate secrets file
###############################################################################

echo
echo "[STEP 1] Validate secrets file"

if [[ ! -f "${SECRETS_FILE}" ]]; then
  echo "[ERROR] Missing secrets file"
  echo "[ERROR] Expected: ${SECRETS_FILE}"
  exit 1
fi

echo "[OK] Secrets file exists"

###############################################################################
# Step 2 - Load secrets
###############################################################################

echo
echo "[STEP 2] Load secrets"

set -a
source "${SECRETS_FILE}"
set +a

echo "[OK] Secrets loaded"

###############################################################################
# Step 3 - Validate required variables
###############################################################################

echo
echo "[STEP 3] Validate required variables"

required_vars=(
  MYSQL_ROOT_PASSWORD
  MYSQL_MONITOR_PASSWORD
  PMM_SERVER_TOKEN
)

for var in "${required_vars[@]}"; do
  if [[ -z "${!var:-}" ]]; then
    echo "[ERROR] Missing variable: ${var}"
    exit 1
  fi
done

echo "[OK] Required variables present"

###############################################################################
# Step 4 - Validate namespace
###############################################################################

echo
echo "[STEP 4] Validate MySQL namespace"

kubectl get namespace "${MYSQL_NAMESPACE}" >/dev/null

echo "[OK] Namespace '${MYSQL_NAMESPACE}' exists"

###############################################################################
# Step 5 - Discover existing PXC secret state
###############################################################################

echo
echo "[STEP 5] Inspect existing PXC secrets"

PXC_SECRET_EXISTS=true
INTERNAL_SECRET_EXISTS=true

if ! kubectl get secret pxc-db-secrets -n "${MYSQL_NAMESPACE}" >/dev/null 2>&1; then
  PXC_SECRET_EXISTS=false
fi

if ! kubectl get secret internal-pxc-db -n "${MYSQL_NAMESPACE}" >/dev/null 2>&1; then
  INTERNAL_SECRET_EXISTS=false
fi

###############################################################################
# Existing deployment path
#
# IMPORTANT:
# Never delete or regenerate an existing live PXC secret. Regenerating the
# operator / replication / proxyadmin / xtrabackup credentials can break the
# running cluster.
###############################################################################

if [[ "${PXC_SECRET_EXISTS}" == "true" ]]; then

  echo "[OK] Existing pxc-db-secrets found"
  echo "[INFO] Preserving all existing PXC credentials"

  echo
  echo "[STEP 6] Validate existing PXC credential keys"

  existing_keys=(
    root
    monitor
    operator
    replication
    proxyadmin
    xtrabackup
  )

  for key in "${existing_keys[@]}"; do
    value_length="$(
      kubectl get secret pxc-db-secrets \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath="{.data.${key}}" |
        wc -c |
        tr -d ' '
    )"

    if [[ "${value_length}" == "0" ]]; then
      echo "[ERROR] Existing pxc-db-secrets is missing key: ${key}"
      echo "[ERROR] Refusing to modify the live credential set"
      exit 1
    fi
  done

  echo "[OK] Existing PXC credentials are intact"

  echo
  echo "[STEP 7] Install PMM 3 token"

  kubectl patch secret pxc-db-secrets \
    -n "${MYSQL_NAMESPACE}" \
    --type=merge \
    -p "{\"stringData\":{\"pmmservertoken\":\"${PMM_SERVER_TOKEN}\"}}"

  echo "[OK] pmmservertoken installed in pxc-db-secrets"

  if [[ "${INTERNAL_SECRET_EXISTS}" == "true" ]]; then
    kubectl patch secret internal-pxc-db \
      -n "${MYSQL_NAMESPACE}" \
      --type=merge \
      -p "{\"stringData\":{\"pmmservertoken\":\"${PMM_SERVER_TOKEN}\"}}"

    echo "[OK] pmmservertoken installed in internal-pxc-db"
  else
    echo "[INFO] internal-pxc-db does not exist; Operator will create/reconcile it"
  fi

else

  echo "[INFO] pxc-db-secrets does not exist; creating initial PXC secrets"

  echo
  echo "[STEP 6] Generate initial internal passwords"

  OPERATOR_PASSWORD="$(openssl rand -base64 24)"
  REPLICATION_PASSWORD="$(openssl rand -base64 24)"
  PROXYADMIN_PASSWORD="$(openssl rand -base64 24)"
  XTRABACKUP_PASSWORD="$(openssl rand -base64 24)"

  echo "[OK] Initial internal passwords generated"

  echo
  echo "[STEP 7] Create pxc-db-secrets"

  kubectl create secret generic pxc-db-secrets \
    -n "${MYSQL_NAMESPACE}" \
    --from-literal=root="${MYSQL_ROOT_PASSWORD}" \
    --from-literal=monitor="${MYSQL_MONITOR_PASSWORD}" \
    --from-literal=operator="${OPERATOR_PASSWORD}" \
    --from-literal=replication="${REPLICATION_PASSWORD}" \
    --from-literal=proxyadmin="${PROXYADMIN_PASSWORD}" \
    --from-literal=xtrabackup="${XTRABACKUP_PASSWORD}" \
    --from-literal=pmmservertoken="${PMM_SERVER_TOKEN}"

  echo "[OK] pxc-db-secrets created"

  echo
  echo "[STEP 8] Create internal-pxc-db"

  kubectl create secret generic internal-pxc-db \
    -n "${MYSQL_NAMESPACE}" \
    --from-literal=root="${MYSQL_ROOT_PASSWORD}" \
    --from-literal=monitor="${MYSQL_MONITOR_PASSWORD}" \
    --from-literal=operator="${OPERATOR_PASSWORD}" \
    --from-literal=replication="${REPLICATION_PASSWORD}" \
    --from-literal=proxyadmin="${PROXYADMIN_PASSWORD}" \
    --from-literal=xtrabackup="${XTRABACKUP_PASSWORD}" \
    --from-literal=pmmservertoken="${PMM_SERVER_TOKEN}"

  echo "[OK] internal-pxc-db created"

fi

###############################################################################
# Step 9 - Validate PMM 3 token presence
###############################################################################

echo
echo "[STEP 9] Validate PMM 3 token presence"

for secret_name in pxc-db-secrets internal-pxc-db; do

  if ! kubectl get secret "${secret_name}" \
      -n "${MYSQL_NAMESPACE}" >/dev/null 2>&1; then
    echo "[ERROR] Secret '${secret_name}' does not exist"
    exit 1
  fi

  token_length="$(
    kubectl get secret "${secret_name}" \
      -n "${MYSQL_NAMESPACE}" \
      -o jsonpath='{.data.pmmservertoken}' |
      wc -c |
      tr -d ' '
  )"

  if [[ "${token_length}" == "0" ]]; then
    echo "[ERROR] Secret '${secret_name}' has no PMM 3 token"
    exit 1
  fi

  echo "[OK] ${secret_name}: pmmservertoken present"
done

###############################################################################
# Complete
###############################################################################

echo
echo "=========================================="
echo "PXC SYSTEM SECRETS READY"
echo "=========================================="
