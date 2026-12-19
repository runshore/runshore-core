#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# REPOSITORY DISCOVERY
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"

###############################################################################
# CONFIGURATION
###############################################################################

NAMESPACE="postgres"

POD="platform-postgres-1"

SECRET_NAME="platform-postgres-app"

###############################################################################
# LOGGING
###############################################################################

LOG_DIR="${RESOURCE_LOG_DIR}"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"

LOG_FILE="${LOG_DIR}/configure_postgresql_observability_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# HEADER
###############################################################################

echo "=================================================="
echo " CONFIGURE POSTGRESQL OBSERVABILITY"
echo "=================================================="

echo "[INFO] Repository Root : ${REPO_ROOT}"
echo "[INFO] Log File        : ${LOG_FILE}"

###############################################################################
# STEP 1 — VALIDATE CLUSTER
###############################################################################

echo
echo "[STEP 1] Validate PostgreSQL cluster"
echo

kubectl get cluster platform-postgres \
-n "${NAMESPACE}"

echo "[OK] PostgreSQL cluster detected"

###############################################################################
# STEP 2 — EXTRACT CREDENTIALS
###############################################################################

echo
echo "[STEP 2] Extract PostgreSQL credentials"
echo

PG_USER=$(
kubectl get secret "${SECRET_NAME}" \
-n "${NAMESPACE}" \
-o jsonpath='{.data.username}' \
| base64 -d
)

PG_PASSWORD=$(
kubectl get secret "${SECRET_NAME}" \
-n "${NAMESPACE}" \
-o jsonpath='{.data.password}' \
| base64 -d
)

PG_DATABASE=$(
kubectl get secret "${SECRET_NAME}" \
-n "${NAMESPACE}" \
-o jsonpath='{.data.dbname}' \
| base64 -d
)

echo "[OK] Credentials extracted"

echo "[INFO] Database : ${PG_DATABASE}"
echo "[INFO] User     : ${PG_USER}"

###############################################################################
# STEP 3 — ENABLE PG_STAT_STATEMENTS
###############################################################################

echo
echo "[STEP 3] Enable pg_stat_statements"
echo

kubectl exec \
-n "${NAMESPACE}" \
"${POD}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
psql \
-h 127.0.0.1 \
-U "${PG_USER}" \
-d "${PG_DATABASE}" \
-c "CREATE EXTENSION IF NOT EXISTS pg_stat_statements;"

echo "[OK] pg_stat_statements enabled"

###############################################################################
# STEP 4 — VALIDATE EXTENSIONS
###############################################################################

echo
echo "[STEP 4] Validate extensions"
echo

kubectl exec \
-n "${NAMESPACE}" \
"${POD}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
psql \
-h 127.0.0.1 \
-U "${PG_USER}" \
-d "${PG_DATABASE}" \
-c "
SELECT
    extname,
    extversion
FROM pg_extension
ORDER BY extname;
"

###############################################################################
# STEP 5 — VALIDATE PRELOAD LIBRARIES
###############################################################################

echo
echo "[STEP 5] Validate preload libraries"
echo

kubectl exec \
-n "${NAMESPACE}" \
"${POD}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
psql \
-h 127.0.0.1 \
-U "${PG_USER}" \
-d "${PG_DATABASE}" \
-c "SHOW shared_preload_libraries;" \
|| true

echo "[INFO] Non-superuser cannot inspect all server settings"
echo "[INFO] pg_stat_statements extension confirms preload success"

###############################################################################
# STEP 6 — VALIDATE PG_STAT_STATEMENTS
###############################################################################

echo
echo "[STEP 6] Validate pg_stat_statements"
echo

kubectl exec \
-n "${NAMESPACE}" \
"${POD}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
psql \
-h 127.0.0.1 \
-U "${PG_USER}" \
-d "${PG_DATABASE}" \
-c "
SELECT
    userid,
    dbid,
    calls,
    total_exec_time
FROM pg_stat_statements
LIMIT 5;
"

###############################################################################
# COMPLETE
###############################################################################

echo
echo "=================================================="
echo " POSTGRESQL OBSERVABILITY CONFIGURED"
echo "=================================================="

echo
echo "[INFO] New Relic telemetry should populate shortly"

echo
echo "[INFO] Log file: ${LOG_FILE}"
