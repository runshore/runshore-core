#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

ROOT_DIR="${HOME}/platform-orchestration-next"

ENV_FILE="${ROOT_DIR}/shared/env/newrelic.env"

echo
echo "BASE_DIR = ${BASE_DIR}"
echo

############################################
# LOAD SHARED ENVIRONMENT
############################################

if [[ -f "${ENV_FILE}" ]]
then
    # shellcheck disable=SC1090
    source "${ENV_FILE}"
else
    echo "[WARN] Missing env file: ${ENV_FILE}"
fi

############################################
# STEP 0 — Environment preparation
############################################

echo "[STEP 0] Checking environment variables..."

echo "======================================"
echo " PREPARE NEWRELIC ENVIRONMENT"
echo "======================================"

############################################
# STEP 1 — Validate cluster access
############################################

echo "[STEP 1] Checking cluster access..."

kubectl cluster-info >/dev/null

echo "[OK] Cluster reachable"

############################################
# STEP 2 — Validate namespaces
############################################

echo "[STEP 2] Checking namespaces..."

kubectl get namespace postgres >/dev/null

kubectl get namespace newrelic >/dev/null 2>&1 \
    || kubectl create namespace newrelic

echo "[OK] Namespaces ready"

############################################
# STEP 3 — Validate Postgres secret
############################################

echo "[STEP 3] Checking Postgres secret..."

SECRET_NAME="platform-postgres-app"

if ! kubectl get secret "${SECRET_NAME}" \
    -n postgres >/dev/null 2>&1
then
    echo "[ERROR] Missing Postgres application secret"
    echo "[HINT] kubectl get secrets -n postgres"
    exit 1
fi

echo "[OK] Secret found: ${SECRET_NAME}"

############################################
# STEP 4 — Extract Postgres credentials
############################################

echo "[STEP 4] Extracting Postgres credentials..."

PG_USER=$(
kubectl get secret "${SECRET_NAME}" \
    -n postgres \
    -o jsonpath='{.data.username}' \
| base64 -d
)

PG_PASSWORD=$(
kubectl get secret "${SECRET_NAME}" \
    -n postgres \
    -o jsonpath='{.data.password}' \
| base64 -d
)

PG_DATABASE=$(
kubectl get secret "${SECRET_NAME}" \
    -n postgres \
    -o jsonpath='{.data.dbname}' \
| base64 -d
)

PG_HOST=$(
kubectl get secret "${SECRET_NAME}" \
    -n postgres \
    -o jsonpath='{.data.host}' \
| base64 -d
)

PG_PORT=$(
kubectl get secret "${SECRET_NAME}" \
    -n postgres \
    -o jsonpath='{.data.port}' \
| base64 -d
)

echo "[OK] Postgres credentials extracted"

############################################
# STEP 5 — Validate PostgreSQL pods
############################################

echo "[STEP 5] Checking Postgres pods..."

POD_NAME=$(
kubectl get pods -n postgres \
    --no-headers \
| awk '/platform-postgres-1/ {print $1; exit}'
)

if [[ -z "${POD_NAME:-}" ]]
then
    echo "[ERROR] No PostgreSQL primary pod found"
    exit 1
fi

echo "[OK] Pod found: ${POD_NAME}"

############################################
# STEP 6 — Validate PostgreSQL connectivity
############################################

echo "[STEP 6] Validating PostgreSQL connectivity..."

kubectl exec \
    -n postgres \
    "${POD_NAME}" \
    -- psql \
        -U postgres \
        -tAc "SELECT now();" >/dev/null

echo "[OK] PostgreSQL connectivity validated"

############################################
# STEP 7 — Validate PostgreSQL service
############################################

echo "[STEP 7] Checking Postgres service..."

if kubectl get svc \
    -n postgres \
    postgres-external-nodeport >/dev/null 2>&1
then
    echo "[OK] NodePort service exists"
else
    echo "[WARN] NodePort service not found"
    echo "[WARN] External exposure may be created later"
fi

############################################
# STEP 8 — Validate New Relic environment
############################################

echo "[STEP 8] Validating New Relic environment..."

: "${CLUSTER_NAME:?Missing CLUSTER_NAME}"

echo "[OK] Environment variables set"

############################################
# COMPLETE
############################################

echo
echo "======================================"
echo " ENVIRONMENT READY"
echo "======================================"
