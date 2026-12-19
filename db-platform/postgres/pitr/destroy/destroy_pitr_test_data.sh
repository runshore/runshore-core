#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# REPOSITORY DISCOVERY
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"

###############################################################################
# LOGGING
###############################################################################

LOG_DIR="${RESOURCE_LOG_DIR}"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"

LOG_FILE="${LOG_DIR}/destroy_pitr_test_data_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# HEADER
###############################################################################

echo "=================================================="
echo " DESTROY PITR TEST DATA"
echo "=================================================="

echo "[INFO] Repository Root : ${REPO_ROOT}"
echo "[INFO] Log file        : ${LOG_FILE}"

NAMESPACE="postgres"

###############################################################################
# STEP 1 — Discover primary pod
###############################################################################

echo
echo "[STEP 1] Discover primary pod"
echo

PRIMARY_POD=$(
kubectl get pods \
-n "${NAMESPACE}" \
-l cnpg.io/cluster=platform-postgres,role=primary \
-o jsonpath='{.items[0].metadata.name}'
)

echo "[OK] Primary pod : ${PRIMARY_POD}"

###############################################################################
# STEP 2 — Extract credentials
###############################################################################

echo
echo "[STEP 2] Extract credentials"
echo

PG_USER=$(
kubectl get secret platform-postgres-app \
-n "${NAMESPACE}" \
-o jsonpath='{.data.username}' \
| base64 -d
)

PG_PASSWORD=$(
kubectl get secret platform-postgres-app \
-n "${NAMESPACE}" \
-o jsonpath='{.data.password}' \
| base64 -d
)

PG_DATABASE=$(
kubectl get cluster \
platform-postgres \
-n "${NAMESPACE}" \
-o jsonpath='{.spec.bootstrap.initdb.database}' \
2>/dev/null || true
)

PG_DATABASE="${PG_DATABASE:-postgres}"

echo "[OK] Database : ${PG_DATABASE}"
echo "[OK] User     : ${PG_USER}"

###############################################################################
# STEP 3 — Remove PITR validation table
###############################################################################

echo
echo "[STEP 3] Remove PITR validation table"
echo

kubectl exec \
-n "${NAMESPACE}" \
"${PRIMARY_POD}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
psql \
-h 127.0.0.1 \
-U "${PG_USER}" \
-d "${PG_DATABASE}" \
-c "
DROP TABLE IF EXISTS pitr_validation;
"

echo "[OK] PITR validation table removed"

###############################################################################
# COMPLETE
###############################################################################

echo
echo "=================================================="
echo " PITR TEST DATA DESTROYED"
echo "=================================================="

echo
echo "[INFO] Log file: ${LOG_FILE}"
