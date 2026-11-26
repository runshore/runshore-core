#!/usr/bin/env bash

set -Eeuo pipefail

echo "=================================================="
echo " PREPARE POSTGRESQL PGBENCH WORKLOAD"
echo "=================================================="

NAMESPACE="postgres"

############################################
# STEP 1 — Discover PostgreSQL pod
############################################

echo
echo "[STEP 1] Discover PostgreSQL pod"
echo

POD_NAME=$(
kubectl get pods \
-n "${NAMESPACE}" \
-l cnpg.io/cluster=platform-postgres \
-o jsonpath='{.items[0].metadata.name}'
)

echo "[OK] PostgreSQL pod: ${POD_NAME}"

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
# STEP 3 — Verify pgbench exists
############################################

echo
echo "[STEP 3] Verify pgbench"
echo

kubectl exec \
-n "${NAMESPACE}" \
"${POD_NAME}" \
-- which pgbench

echo "[OK] pgbench available"

############################################
# STEP 4 — Initialize pgbench schema
############################################

echo
echo "[STEP 4] Initialize pgbench schema"
echo

kubectl exec \
-n "${NAMESPACE}" \
"${POD_NAME}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
pgbench \
-i \
-s 10 \
-h 127.0.0.1 \
-U "${PG_USER}" \
"${PG_DATABASE}"

echo "[OK] pgbench schema initialized"

############################################
# STEP 5 — Validate pgbench tables
############################################

echo
echo "[STEP 5] Validate pgbench tables"
echo

kubectl exec \
-n "${NAMESPACE}" \
"${POD_NAME}" \
-- env PGPASSWORD="${PG_PASSWORD}" \
psql \
-h 127.0.0.1 \
-U "${PG_USER}" \
-d "${PG_DATABASE}" \
-c '\dt'

echo
echo "[OK] pgbench workload ready"

echo
echo "=================================================="
echo " PGBENCH WORKLOAD READY"
echo "=================================================="

