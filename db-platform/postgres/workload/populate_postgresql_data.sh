#!/usr/bin/env bash

set -Eeuo pipefail

NAMESPACE="postgres"
SECRET_NAME="platform-postgres-app"
POD_NAME="platform-postgres-1"

echo "=========================================="
echo " POPULATE POSTGRESQL TEST DATA"
echo "=========================================="

############################################
# STEP 1 — Extract credentials
############################################

echo
echo "[STEP 1] Extract credentials"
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

############################################
# STEP 2 — Create workload table
############################################

echo
echo "[STEP 2] Create workload table"
echo

kubectl exec \
-n "${NAMESPACE}" \
"${POD_NAME}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
psql \
-U "${PG_USER}" \
-d "${PG_DATABASE}" <<'SQL'

CREATE TABLE IF NOT EXISTS replication_test (
    id serial primary key,
    created_at timestamptz default now(),
    note text
);

SQL

echo "[OK] Table ready"

############################################
# STEP 3 — Populate workload
####################################################################pulate workload"
echo

kubectl exec \
-n "${NAMESPACE}" \
"${POD_NAME}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
psql \
-U "${PG_USER}" \
-d "${PG_DATABASE}" <<'SQL'

INSERT INTO replication_test(note)
SELECT 'platform validation row'
FROM generate_series(1,1000);

SQL

echo "[OK] Workload populated"

############################################
# STEP 4 — Validate row count
############################################

echo
echo "[STEP 4] Validate row count"
echo

kubectl exec \
-n "${NAMESPACE}" \
"${POD_NAME}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
psql \
-U "${PG_USER}" \
-d "${PG_DATABASE}" \
-c "SELECT COUNT(*) FROM replication_test;"

echo
echo "=========================================="
echo " POSTGRESQL TEST DATA READY"
echo "=========================================="
