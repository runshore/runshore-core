#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# POSTGRES -> SPLUNK DOCKER VALIDATION
#
# Validates:
#   1. PostgreSQL container
#   2. Splunk container
#   3. assessment-net
#   4. PostgreSQL OTel monitoring role
#   5. PostgreSQL OTel collector
#   6. PostgreSQL OTel configuration
#   7. PostgreSQL Docker log collector
#   8. Docker socket access
#   9. OTel collector runtime health
#
# Docker scope only.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

POSTGRES_CONTAINER="${POSTGRES_CONTAINER:-postgres-assessment}"
SPLUNK_CONTAINER="${SPLUNK_CONTAINER:-splunk-assessment}"

LOG_COLLECTOR_CONTAINER="${LOG_COLLECTOR_CONTAINER:-postgres-splunk-collector}"
OTEL_COLLECTOR_CONTAINER="${OTEL_COLLECTOR_CONTAINER:-postgres-splunk-otel}"

POSTGRES_OTEL_USER="${POSTGRES_OTEL_USER:-otel}"

STATE_DIR="${ROOT_DIR}/shared/state/splunk/postgres"
OTEL_CONFIG_FILE="${STATE_DIR}/otel-config.yaml"
OTEL_PASSWORD_FILE="${STATE_DIR}/otel-password"

###############################################################################
# Preconditions
###############################################################################

command -v docker >/dev/null 2>&1 || {
    echo "[ERROR] docker is unavailable."
    exit 1
}

docker info >/dev/null 2>&1 || {
    echo "[ERROR] Docker daemon is unavailable."
    exit 1
}

###############################################################################
# Header
###############################################################################

echo
echo "=================================================="
echo " VALIDATE POSTGRES -> SPLUNK DOCKER OBSERVABILITY"
echo "=================================================="
echo

###############################################################################
# STEP 1
###############################################################################

echo "[STEP 1] Validate PostgreSQL"

docker ps --format '{{.Names}}' |
    grep -qx "${POSTGRES_CONTAINER}" || {
    echo "[ERROR] PostgreSQL container is not running:"
    echo "        ${POSTGRES_CONTAINER}"
    exit 1
}

echo "[PASS] PostgreSQL container running: ${POSTGRES_CONTAINER}"

###############################################################################
# STEP 2
###############################################################################

echo
echo "[STEP 2] Validate Splunk"

docker ps --format '{{.Names}}' |
    grep -qx "${SPLUNK_CONTAINER}" || {
    echo "[ERROR] Splunk container is not running:"
    echo "        ${SPLUNK_CONTAINER}"
    exit 1
}

echo "[PASS] Splunk container running: ${SPLUNK_CONTAINER}"

###############################################################################
# STEP 3
###############################################################################

echo
echo "[STEP 3] Validate assessment network"

docker network inspect assessment-net >/dev/null 2>&1 || {
    echo "[ERROR] Docker network assessment-net does not exist."
    exit 1
}

echo "[PASS] assessment-net exists"

###############################################################################
# STEP 4
###############################################################################

echo
echo "[STEP 4] Validate PostgreSQL monitoring role"

ROLE_RESULT="$(
    docker exec \
        "${POSTGRES_CONTAINER}" \
        psql \
            -U postgres \
            -d postgres \
            -v ON_ERROR_STOP=1 \
            -tAc \
            "SELECT CASE
                WHEN rolcanlogin
                 AND pg_has_role(
                       '${POSTGRES_OTEL_USER}',
                       'pg_monitor',
                       'member'
                     )
                THEN 'PASS'
                ELSE 'FAIL'
             END
             FROM pg_roles
             WHERE rolname='${POSTGRES_OTEL_USER}';"
)"

if [[ "${ROLE_RESULT}" != "PASS" ]]; then
    echo "[ERROR] PostgreSQL OTel monitoring role is not correctly configured:"
    echo "        ${POSTGRES_OTEL_USER}"
    exit 1
fi

echo "[PASS] PostgreSQL OTel monitoring role configured."

###############################################################################
# STEP 5
###############################################################################

echo
echo "[STEP 5] Validate pg_stat_database access"

PRIVILEGE_RESULT="$(
    docker exec \
        "${POSTGRES_CONTAINER}" \
        psql \
            -U postgres \
            -d postgres \
            -v ON_ERROR_STOP=1 \
            -tAc \
            "SELECT has_table_privilege(
                '${POSTGRES_OTEL_USER}',
                'pg_catalog.pg_stat_database',
                'SELECT'
             );"
)"

if [[ "${PRIVILEGE_RESULT}" != "t" ]]; then
    echo "[ERROR] PostgreSQL OTel user lacks SELECT on pg_stat_database."
    exit 1
fi

echo "[PASS] PostgreSQL pg_stat_database monitoring privilege configured."

###############################################################################
# STEP 6
###############################################################################

echo
echo "[STEP 6] Validate persisted OTel credential"

if [[ ! -f "${OTEL_PASSWORD_FILE}" ]]; then
    echo "[ERROR] PostgreSQL OTel password state is missing:"
    echo "        ${OTEL_PASSWORD_FILE}"
    exit 1
fi

OTEL_PASSWORD="$(tr -d '\r\n' < "${OTEL_PASSWORD_FILE}")"

if [[ -z "${OTEL_PASSWORD}" ]]; then
    echo "[ERROR] PostgreSQL OTel password state is empty."
    exit 1
fi

unset OTEL_PASSWORD

echo "[PASS] PostgreSQL OTel credential state exists."

###############################################################################
# STEP 7
###############################################################################

echo
echo "[STEP 7] Validate PostgreSQL OTel configuration"

if [[ ! -f "${OTEL_CONFIG_FILE}" ]]; then
    echo "[ERROR] PostgreSQL OTel configuration is missing:"
    echo "        ${OTEL_CONFIG_FILE}"
    exit 1
fi

grep -q '^  postgresql:$' "${OTEL_CONFIG_FILE}" || {
    echo "[ERROR] PostgreSQL receiver is missing."
    exit 1
}

grep -q '^    endpoint: postgres-assessment:5432$' \
    "${OTEL_CONFIG_FILE}" || {
    echo "[ERROR] PostgreSQL receiver endpoint is incorrect."
    exit 1
}

grep -q '^    metrics/postgresql:$' \
    "${OTEL_CONFIG_FILE}" || {
    echo "[ERROR] PostgreSQL metrics pipeline is missing."
    exit 1
}

grep -q 'splunk_hec/postgresql_metrics:' \
    "${OTEL_CONFIG_FILE}" || {
    echo "[ERROR] PostgreSQL Splunk HEC metrics exporter is missing."
    exit 1
}

echo "[PASS] PostgreSQL OTel configuration validated."

###############################################################################
# STEP 8
###############################################################################

echo
echo "[STEP 8] Validate PostgreSQL OTel collector"

docker ps --format '{{.Names}}' |
    grep -qx "${OTEL_COLLECTOR_CONTAINER}" || {
    echo "[ERROR] PostgreSQL OTel collector is not running:"
    echo "        ${OTEL_COLLECTOR_CONTAINER}"
    exit 1
}

OTEL_STATUS="$(
    docker inspect \
        --format '{{.State.Status}}' \
        "${OTEL_COLLECTOR_CONTAINER}"
)"

[[ "${OTEL_STATUS}" == "running" ]] || {
    echo "[ERROR] PostgreSQL OTel collector state is:"
    echo "        ${OTEL_STATUS}"
    exit 1
}

echo "[PASS] PostgreSQL OTel collector running."

###############################################################################
# STEP 9
###############################################################################

echo
echo "[STEP 9] Validate OTel collector runtime"

OTEL_LOGS="$(
    docker logs \
        --tail 200 \
        "${OTEL_COLLECTOR_CONTAINER}" \
        2>&1 || true
)"

if printf '%s\n' "${OTEL_LOGS}" |
    grep -Eqi \
    'error starting|failed to start|configuration error|cannot unmarshal|invalid configuration'
then
    echo "[ERROR] OTel collector reports a startup/configuration error."
    echo
    printf '%s\n' "${OTEL_LOGS}"
    exit 1
fi

if printf '%s\n' "${OTEL_LOGS}" |
    grep -Eqi \
    'password authentication failed|authentication failed|access denied|failed to connect'
then
    echo "[ERROR] OTel collector reports a PostgreSQL authentication/connection error."
    echo
    printf '%s\n' "${OTEL_LOGS}"
    exit 1
fi

echo "[PASS] PostgreSQL OTel collector runtime is clean."

###############################################################################
# STEP 10
###############################################################################

echo
echo "[STEP 10] Validate PostgreSQL Docker log collector"

docker ps --format '{{.Names}}' |
    grep -qx "${LOG_COLLECTOR_CONTAINER}" || {
    echo "[ERROR] PostgreSQL Docker log collector is not running:"
    echo "        ${LOG_COLLECTOR_CONTAINER}"
    exit 1
}

LOG_STATUS="$(
    docker inspect \
        --format '{{.State.Status}}' \
        "${LOG_COLLECTOR_CONTAINER}"
)"

[[ "${LOG_STATUS}" == "running" ]] || {
    echo "[ERROR] PostgreSQL Docker log collector state is:"
    echo "        ${LOG_STATUS}"
    exit 1
}

echo "[PASS] PostgreSQL Docker log collector running."

###############################################################################
# STEP 11
###############################################################################

echo
echo "[STEP 11] Validate Docker socket access"

docker inspect "${LOG_COLLECTOR_CONTAINER}" \
    --format '{{range .Mounts}}{{.Source}} -> {{.Destination}}{{"\n"}}{{end}}' |
    grep -q '/var/run/docker.sock' || {
    echo "[ERROR] PostgreSQL log collector does not have Docker socket access."
    exit 1
}

echo "[PASS] Docker socket mounted."

###############################################################################
# STEP 12
###############################################################################

echo
echo "[STEP 12] Validate PostgreSQL Docker log stream"

docker logs "${LOG_COLLECTOR_CONTAINER}" 2>&1 |
    grep -q 'Following Docker logs for' || {
    echo "[ERROR] PostgreSQL log collector is not attached to the PostgreSQL log stream."
    exit 1
}

echo "[PASS] PostgreSQL collector attached to Docker log stream."

###############################################################################
# COMPLETE
###############################################################################

echo
echo "=================================================="
echo " POSTGRES -> SPLUNK DOCKER VALIDATION PASSED"
echo "=================================================="
echo
echo "Validated:"
echo "  PostgreSQL"
echo "  Splunk"
echo "  assessment-net"
echo "  PostgreSQL OTel monitoring role"
echo "  pg_stat_database privilege"
echo "  persisted OTel credential"
echo "  PostgreSQL OTel configuration"
echo "  PostgreSQL OTel collector"
echo "  PostgreSQL Docker log collector"
echo "  Docker socket access"
echo "  PostgreSQL Docker log stream"
echo
