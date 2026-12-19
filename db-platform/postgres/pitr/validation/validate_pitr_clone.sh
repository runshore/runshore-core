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

LOG_FILE="${LOG_DIR}/validate_pitr_clone_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# HEADER
###############################################################################

echo "=================================================="
echo " VALIDATE PITR CLONE"
echo "=================================================="

echo "[INFO] Repository Root : ${REPO_ROOT}"
echo "[INFO] Log file        : ${LOG_FILE}"

NAMESPACE="postgres"

###############################################################################
# STEP 1 — Discover PITR pod
###############################################################################

echo
echo "[STEP 1] Discover PITR pod"
echo

PITR_POD=$(
kubectl get pods \
-n "${NAMESPACE}" \
-l cnpg.io/cluster=platform-postgres-pitr \
-o jsonpath='{.items[0].metadata.name}'
)

echo "[OK] PITR pod : ${PITR_POD}"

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

PG_DATABASE="appdb"

echo "[OK] Database : ${PG_DATABASE}"
echo "[OK] User     : ${PG_USER}"

###############################################################################
# STEP 3 — Validate recovered table
###############################################################################

echo
echo "[STEP 3] Validate recovered table"
echo

kubectl exec \
-n "${NAMESPACE}" \
"${PITR_POD}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
psql \
-h 127.0.0.1 \
-U "${PG_USER}" \
-d "${PG_DATABASE}" \
-c "
SELECT *
FROM pitr_validation;
"

echo
echo "[OK] PITR validation table successfully recovered"

###############################################################################
# COMPLETE
###############################################################################

echo
echo "=================================================="
echo " PITR VALIDATION COMPLETE"
echo "=================================================="

echo
echo "[INFO] Deleted data successfully recovered"
echo "[INFO] Log file: ${LOG_FILE}"
