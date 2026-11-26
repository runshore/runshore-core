#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# REPOSITORY DISCOVERY
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"

###############################################################################
# LOGGING
###############################################################################

LOG_DIR="${RESOURCE_LOG_DIR}"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"

LOG_FILE="${LOG_DIR}/teardown_postgresql_testing_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# HEADER
###############################################################################

echo "=================================================="
echo " TEARDOWN POSTGRESQL TESTING"
echo "=================================================="

echo "[INFO] Repository Root : ${REPO_ROOT}"
echo "[INFO] Log file        : ${LOG_FILE}"

NAMESPACE="postgres"

############################################
# STEP 1 — Discover PostgreSQL pods
############################################

echo
echo "[STEP 1] Discover PostgreSQL pods"
echo

PRIMARY_POD=$(
kubectl get pods \
-n "${NAMESPACE}" \
-l cnpg.io/cluster=platform-postgres,role=primary \
-o jsonpath='{.items[0].metadata.name}'
)

REPLICA_POD=$(
kubectl get pods \
-n "${NAMESPACE}" \
-l cnpg.io/cluster=platform-postgres,role=replica \
-o jsonpath='{.items[0].metadata.name}'
)

echo "[OK] Primary pod : ${PRIMARY_POD}"
echo "[OK] Replica pod : ${REPLICA_POD}"

############################################
# STEP 2 — Extract credentials
############################################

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

############################################
# STEP 3 — Display active pgbench sessions
############################################

echo
echo "[STEP 3] Display active pgbench sessions"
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
SELECT
    pid,
    usename,
    application_name,
    client_addr,
    state,
    query
FROM pg_stat_activity
WHERE query LIKE '%pgbench%'
OR application_name LIKE '%pgbench%';
"

echo
echo "[INFO] pgbench workloads are bounded workloads"
echo "[INFO] Existing sessions will naturally terminate"

############################################
# STEP 4 — Drop replication test table
############################################

echo
echo "[STEP 4] Drop replication test table"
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
DROP TABLE IF EXISTS replication_test;
"

echo "[OK] replication_test removed"

############################################
# STEP 5 — Drop pgbench tables
############################################

echo
echo "[STEP 5] Drop pgbench tables"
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
DROP TABLE IF EXISTS pgbench_accounts CASCADE;
DROP TABLE IF EXISTS pgbench_branches CASCADE;
DROP TABLE IF EXISTS pgbench_history CASCADE;
DROP TABLE IF EXISTS pgbench_tellers CASCADE;
"

echo "[OK] pgbench tables removed"

############################################
# STEP 6 — Vacuum database
############################################

echo
echo "[STEP 6] Vacuum database"
echo

kubectl exec \
-n "${NAMESPACE}" \
"${PRIMARY_POD}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
vacuumdb \
-h 127.0.0.1 \
-U "${PG_USER}" \
-d "${PG_DATABASE}" \
--analyze

echo "[OK] Database vacuum complete"

############################################
# STEP 7 — Validate cleanup
############################################

echo
echo "[STEP 7] Validate cleanup"
echo

kubectl exec \
-n "${NAMESPACE}" \
"${PRIMARY_POD}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
psql \
-h 127.0.0.1 \
-U "${PG_USER}" \
-d "${PG_DATABASE}" \
-c '\dt'

############################################
# STEP 8 — Display remaining connections
############################################

echo
echo "[STEP 8] Display remaining connections"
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
SELECT
    pid,
    usename,
    state,
    application_name
FROM pg_stat_activity
ORDER BY pid;
"

############################################
# COMPLETE
############################################

echo
echo "=================================================="
echo " POSTGRESQL TESTING TEARDOWN COMPLETE"
echo "=================================================="

echo
echo "[INFO] Log file: ${LOG_FILE}"
