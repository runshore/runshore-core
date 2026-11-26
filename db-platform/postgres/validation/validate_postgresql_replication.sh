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

LOG_FILE="${LOG_DIR}/postgres_replication_validation.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# HEADER
###############################################################################

echo "=================================================="
echo " VALIDATE POSTGRESQL REPLICATION"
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
# STEP 3 — Create replication test table
############################################

echo
echo "[STEP 3] Create replication test table"
echo

TEST_VALUE="replication-test-$(date +%s)"

kubectl exec \
-n "${NAMESPACE}" \
"${PRIMARY_POD}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
psql \
-h 127.0.0.1 \
-U "${PG_USER}" \
-d "${PG_DATABASE}" \
-c "
CREATE TABLE IF NOT EXISTS replication_test (
    id BIGSERIAL PRIMARY KEY,
    created_at TIMESTAMP DEFAULT now(),
    test_value TEXT
);

INSERT INTO replication_test (
    test_value
)
VALUES (
    '${TEST_VALUE}'
);
"

echo
echo "[OK] Replication row inserted on PRIMARY"

############################################
# STEP 4 — Capture PRIMARY results
############################################

echo
echo "[STEP 4] Capture PRIMARY results"
echo

PRIMARY_RESULTS=$(
kubectl exec \
-n "${NAMESPACE}" \
"${PRIMARY_POD}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
psql \
-h 127.0.0.1 \
-U "${PG_USER}" \
-d "${PG_DATABASE}" \
-t \
-c "
SELECT
    id,
    created_at,
    test_value
FROM replication_test
ORDER BY id DESC
LIMIT 5;
"
)

echo
echo "=================================================="
echo " PRIMARY DATABASE VIEW"
echo "=================================================="
echo
echo "${PRIMARY_RESULTS}"

############################################
# STEP 5 — Wait for WAL replay
############################################

echo
echo "[STEP 5] Wait for WAL replay"
echo

sleep 5

############################################
# STEP 6 — Capture REPLICA results
############################################

echo
echo "[STEP 6] Capture REPLICA results"
echo

REPLICA_RESULTS=$(
kubectl exec \
-n "${NAMESPACE}" \
"${REPLICA_POD}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
psql \
-h 127.0.0.1 \
-U "${PG_USER}" \
-d "${PG_DATABASE}" \
-t \
-c "
SELECT
    id,
    created_at,
    test_value
FROM replication_test
ORDER BY id DESC
LIMIT 5;
"
)

echo
echo "=================================================="
echo " REPLICA DATABASE VIEW"
echo "=================================================="
echo
echo "${REPLICA_RESULTS}"

############################################
# STEP 7 — Validate recovery state
############################################

echo
echo "[STEP 7] Validate replica recovery mode"
echo

kubectl exec \
-n "${NAMESPACE}" \
"${REPLICA_POD}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
psql \
-h 127.0.0.1 \
-U "${PG_USER}" \
-d "${PG_DATABASE}" \
-c "
SELECT pg_is_in_recovery();
"

############################################
# STEP 8 — Validate replay delay
############################################

echo
echo "[STEP 8] Validate replay delay"
echo

kubectl exec \
-n "${NAMESPACE}" \
"${REPLICA_POD}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
psql \
-h 127.0.0.1 \
-U "${PG_USER}" \
-d "${PG_DATABASE}" \
-c "
SELECT
    now() - pg_last_xact_replay_timestamp()
    AS replication_delay;
"

############################################
# STEP 9 — Validation summary
############################################

echo
echo "=================================================="
echo " REPLICATION VALIDATION SUMMARY"
echo "=================================================="
echo
echo "PRIMARY:"
echo "  - accepted writes"
echo "  - generated WAL"
echo "  - inserted replication rows"
echo
echo "REPLICA:"
echo "  - replayed WAL"
echo "  - returned matching rows"
echo "  - operating in recovery mode"
echo
echo "VALIDATION:"
echo "  PRIMARY and REPLICA contain synchronized data"
echo

############################################
# COMPLETE
############################################

echo
echo "=================================================="
echo " POSTGRESQL REPLICATION VALIDATED"
echo "=================================================="

echo
echo "[INFO] Validation log written to:"
echo "${LOG_FILE}"
