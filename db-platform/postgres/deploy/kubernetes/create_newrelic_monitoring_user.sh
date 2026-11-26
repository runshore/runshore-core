#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Directories
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

###############################################################################
# Environment
###############################################################################

source "${ROOT_DIR}/shared/env/platform.env"

POSTGRES_NAMESPACE="${POSTGRES_NAMESPACE:-postgres}"
POSTGRES_CLUSTER="${POSTGRES_CLUSTER:-platform-postgres}"

MONITOR_SECRET="${POSTGRES_MONITOR_SECRET:-postgres-monitoring}"

SECRET_MANIFEST="${ROOT_DIR}/db-platform/postgres/manifests/security/newrelic-monitor-secret.yaml"

###############################################################################
# Banner
###############################################################################

echo
echo "=========================================="
echo " CREATE NEW RELIC MONITORING USER"
echo "=========================================="

###############################################################################
# STEP 1 — Validate prerequisites
###############################################################################

echo
echo "[STEP 1] Validate prerequisites"

command -v kubectl >/dev/null 2>&1 || {
    echo "[ERROR] kubectl unavailable"
    exit 1
}

kubectl get --raw='/readyz' \
    --request-timeout=10s \
    >/dev/null


kubectl get namespace \
    "${POSTGRES_NAMESPACE}" \
    >/dev/null

kubectl get cluster.postgresql.cnpg.io \
    "${POSTGRES_CLUSTER}" \
    -n "${POSTGRES_NAMESPACE}" \
    >/dev/null

echo "[OK] Prerequisites available"

###############################################################################
# STEP 2 — Converge monitoring secret
###############################################################################

echo
echo "[STEP 2] Converge PostgreSQL monitoring secret"

# >>> dbplat-monitor-secret-generated >>>
# The monitoring password is platform-owned: generated once per install, never shown,
# kept in the cluster Secret. A manifest is only used if one exists (developer setup);
# an existing Secret is reused so REGISTER can run any number of times.
if [[ -f "${SECRET_MANIFEST}" ]]; then
    kubectl apply -f "${SECRET_MANIFEST}"
elif kubectl get secret "${MONITOR_SECRET}" -n "${POSTGRES_NAMESPACE}" >/dev/null 2>&1; then
    echo "[OK] Reusing existing monitoring secret (password unchanged)"
else
    kubectl create secret generic "${MONITOR_SECRET}" \
        -n "${POSTGRES_NAMESPACE}" \
        --from-literal=username=newrelic_monitor \
        --from-literal=password="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')" \
        --from-literal=database=appdb \
        --from-literal=host="${POSTGRES_CLUSTER}-rw" \
        --from-literal=port=5432 >/dev/null
    echo "[OK] Monitoring secret created with a generated password (not shown)"
fi
# <<< dbplat-monitor-secret-generated <<<

kubectl get secret \
    "${MONITOR_SECRET}" \
    -n "${POSTGRES_NAMESPACE}" \
    >/dev/null

echo "[OK] Monitoring secret available: ${MONITOR_SECRET}"

###############################################################################
# STEP 3 — Read monitoring credentials
###############################################################################

echo
echo "[STEP 3] Read monitoring credentials"

decode_secret() {
    local key="$1"

    kubectl get secret \
        "${MONITOR_SECRET}" \
        -n "${POSTGRES_NAMESPACE}" \
        -o "jsonpath={.data.${key}}" |
    base64 --decode
}

MONITOR_USER="$(decode_secret username)"
MONITOR_PASSWORD="$(decode_secret password)"
MONITOR_DATABASE="$(decode_secret database)"

[[ -n "${MONITOR_USER}" ]] || {
    echo "[ERROR] Monitoring username is empty"
    exit 1
}

[[ -n "${MONITOR_PASSWORD}" ]] || {
    echo "[ERROR] Monitoring password is empty"
    exit 1
}

[[ -n "${MONITOR_DATABASE}" ]] || {
    echo "[ERROR] Monitoring database is empty"
    exit 1
}

echo "[OK] Monitoring credentials loaded"
echo "[INFO] User     : ${MONITOR_USER}"
echo "[INFO] Database : ${MONITOR_DATABASE}"

###############################################################################
# STEP 4 — Discover CNPG primary
###############################################################################

echo
echo "[STEP 4] Discover CNPG primary"

PRIMARY_POD="$(
    kubectl get cluster.postgresql.cnpg.io \
        "${POSTGRES_CLUSTER}" \
        -n "${POSTGRES_NAMESPACE}" \
        -o jsonpath='{.status.currentPrimary}' \
        2>/dev/null || true
)"

if [[ -z "${PRIMARY_POD}" ]]; then
    PRIMARY_POD="$(
        kubectl get pods \
            -n "${POSTGRES_NAMESPACE}" \
            -l "cnpg.io/cluster=${POSTGRES_CLUSTER},cnpg.io/instanceRole=primary" \
            -o jsonpath='{.items[0].metadata.name}' \
            2>/dev/null || true
    )"
fi

[[ -n "${PRIMARY_POD}" ]] || {
    echo "[ERROR] Unable to discover CNPG primary pod"
    exit 1
}

echo "[OK] Primary pod: ${PRIMARY_POD}"

###############################################################################
# STEP 5 — Converge monitoring role
###############################################################################

echo
echo "[STEP 5] Converge PostgreSQL monitoring role"

kubectl exec \
    -i \
    -n "${POSTGRES_NAMESPACE}" \
    "${PRIMARY_POD}" -- \
    psql \
        -U postgres \
        -d postgres \
        -v ON_ERROR_STOP=1 \
        -v monitor_user="${MONITOR_USER}" \
        -v monitor_password="${MONITOR_PASSWORD}" <<'SQL'
SELECT format(
    'CREATE ROLE %I LOGIN',
    :'monitor_user'
)
WHERE NOT EXISTS (
    SELECT 1
    FROM pg_roles
    WHERE rolname = :'monitor_user'
)
\gexec

SELECT format(
    'ALTER ROLE %I LOGIN PASSWORD %L',
    :'monitor_user',
    :'monitor_password'
)
\gexec

SELECT format(
    'GRANT pg_monitor TO %I',
    :'monitor_user'
)
\gexec
SQL

echo "[OK] PostgreSQL monitoring role converged"

###############################################################################
# STEP 6 — Validate monitoring role
###############################################################################

echo
echo "[STEP 6] Validate monitoring role"

ROLE_CHECK="$(
    kubectl exec \
        -n "${POSTGRES_NAMESPACE}" \
        "${PRIMARY_POD}" -- \
        psql \
            -U postgres \
            -d postgres \
            -Atqc \
            "SELECT rolname FROM pg_roles WHERE rolname='${MONITOR_USER}';"
)"

if [[ "${ROLE_CHECK}" != "${MONITOR_USER}" ]]; then
    echo "[ERROR] Monitoring role validation failed"
    exit 1
fi

MEMBERSHIP_CHECK="$(
    kubectl exec \
        -n "${POSTGRES_NAMESPACE}" \
        "${PRIMARY_POD}" -- \
        psql \
            -U postgres \
            -d postgres \
            -Atqc \
            "SELECT pg_has_role('${MONITOR_USER}', 'pg_monitor', 'MEMBER');"
)"

if [[ "${MEMBERSHIP_CHECK}" != "t" ]]; then
    echo "[ERROR] ${MONITOR_USER} is not a member of pg_monitor"
    exit 1
fi

echo "[OK] Monitoring role exists"
echo "[OK] pg_monitor granted"

echo
echo "=========================================="
echo " NEW RELIC MONITORING USER READY"
echo "=========================================="
echo
