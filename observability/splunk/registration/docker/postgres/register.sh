#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# POSTGRES -> SPLUNK DOCKER REGISTRATION
#
# Converges:
#   1. PostgreSQL Docker logs -> Splunk HEC
#   2. PostgreSQL database metrics -> Splunk HEC through Splunk OTel Collector
#
# Docker scope only.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

RUNTIME_ENV="${ROOT_DIR}/observability/splunk/deploy/docker/runtime.env"

STATE_DIR="${ROOT_DIR}/shared/state/splunk/postgres"
HEC_TOKEN_FILE="${ROOT_DIR}/shared/state/splunk/hec-token"

POSTGRES_CONTAINER="${POSTGRES_CONTAINER:-postgres-assessment}"
SPLUNK_CONTAINER="${SPLUNK_CONTAINER:-splunk-assessment}"

LOG_COLLECTOR_CONTAINER="${LOG_COLLECTOR_CONTAINER:-postgres-splunk-collector}"
OTEL_COLLECTOR_CONTAINER="${OTEL_COLLECTOR_CONTAINER:-postgres-splunk-otel}"

OTEL_IMAGE="${POSTGRES_OTEL_IMAGE:-quay.io/signalfx/splunk-otel-collector:0.157.0}"

POSTGRES_OTEL_USER="${POSTGRES_OTEL_USER:-otel}"
POSTGRES_OTEL_PASSWORD_FILE="${STATE_DIR}/otel-password"
POSTGRES_OTEL_CONFIG_FILE="${STATE_DIR}/otel-config.yaml"
POSTGRES_OTEL_STORAGE="${STATE_DIR}/otel-storage"

SPLUNK_METRICS_INDEX="${SPLUNK_METRICS_INDEX:-main}"
SPLUNK_METRICS_SOURCE="${SPLUNK_METRICS_SOURCE:-postgres}"
SPLUNK_METRICS_SOURCETYPE="${SPLUNK_METRICS_SOURCETYPE:-postgres:otel}"

POSTGRES_OTEL_COLLECTION_INTERVAL="${POSTGRES_OTEL_COLLECTION_INTERVAL:-10s}"

###############################################################################
# Configuration
###############################################################################

[[ -f "${RUNTIME_ENV}" ]] || {
    echo "[ERROR] Missing Splunk runtime configuration:"
    echo "        ${RUNTIME_ENV}"
    exit 1
}

# shellcheck disable=SC1090
source "${RUNTIME_ENV}"

: "${SPLUNK_HEC_PORT:?SPLUNK_HEC_PORT is not defined}"

# shared end-to-end delivery check (same for every database)
# shellcheck disable=SC1090
source "${SCRIPT_DIR}/../lib/prove_delivery.sh"

###############################################################################
# Preconditions
###############################################################################

command -v docker >/dev/null 2>&1 || {
    echo "[ERROR] docker is unavailable."
    exit 1
}

command -v curl >/dev/null 2>&1 || {
    echo "[ERROR] curl is unavailable."
    exit 1
}

command -v openssl >/dev/null 2>&1 || {
    echo "[ERROR] openssl is unavailable."
    exit 1
}

docker info >/dev/null 2>&1 || {
    echo "[ERROR] Docker daemon is unavailable."
    exit 1
}

mkdir -p "${STATE_DIR}" "${POSTGRES_OTEL_STORAGE}"

chmod 700 "${STATE_DIR}" "${POSTGRES_OTEL_STORAGE}"

###############################################################################
# HEC TOKEN
###############################################################################

[[ -f "${HEC_TOKEN_FILE}" ]] || {
    echo "[ERROR] Splunk HEC token state does not exist:"
    echo "        ${HEC_TOKEN_FILE}"
    echo "[ERROR] Deploy Splunk first:"
    echo "        observability/splunk/deploy/docker/deploy.sh"
    exit 1
}

SPLUNK_HEC_TOKEN="$(tr -d '\r\n' < "${HEC_TOKEN_FILE}")"

if [[ ! "${SPLUNK_HEC_TOKEN}" =~ ^[0-9A-Za-z-]{32,64}$ ]]; then
    echo "[ERROR] Splunk HEC token state is malformed (length ${#SPLUNK_HEC_TOKEN}; value not shown)."
    echo "[ERROR] Re-run Splunk DEPLOY to recreate ${HEC_TOKEN_FILE}."
    exit 1
fi

###############################################################################
# HEADER
###############################################################################

echo
echo "=================================================="
echo " POSTGRES -> SPLUNK DOCKER OBSERVABILITY"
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

echo "[PASS] PostgreSQL container: ${POSTGRES_CONTAINER}"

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

echo "[PASS] Splunk container: ${SPLUNK_CONTAINER}"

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
echo "[STEP 4] Validate PostgreSQL Docker log API"

docker logs \
    --tail 1 \
    "${POSTGRES_CONTAINER}" >/dev/null 2>&1 || {
    echo "[ERROR] Docker Engine cannot read PostgreSQL logs."
    exit 1
}

echo "[PASS] Docker Engine log API available."

###############################################################################
# STEP 5
###############################################################################

echo
echo "[STEP 5] Validate PostgreSQL administrative access"

docker exec \
    "${POSTGRES_CONTAINER}" \
    psql \
        -U postgres \
        -d postgres \
        -v ON_ERROR_STOP=1 \
        -tAc 'SELECT current_user;' >/dev/null || {
    echo "[ERROR] PostgreSQL administrative access failed."
    exit 1
}

echo "[PASS] PostgreSQL administrative access available."

###############################################################################
# STEP 6
###############################################################################

echo
echo "[STEP 6] Resolve PostgreSQL OTel monitoring credential"

if [[ -f "${POSTGRES_OTEL_PASSWORD_FILE}" ]]; then

    POSTGRES_OTEL_PASSWORD="$(
        tr -d '\r\n' < "${POSTGRES_OTEL_PASSWORD_FILE}"
    )"

    [[ -n "${POSTGRES_OTEL_PASSWORD}" ]] || {
        echo "[ERROR] Persisted PostgreSQL OTel password is empty."
        exit 1
    }

    echo "[INFO] Reusing persisted PostgreSQL OTel monitoring credential."

else

    POSTGRES_OTEL_PASSWORD="$(openssl rand -hex 24)"

    printf '%s\n' "${POSTGRES_OTEL_PASSWORD}" \
        > "${POSTGRES_OTEL_PASSWORD_FILE}"

    chmod 600 "${POSTGRES_OTEL_PASSWORD_FILE}"

    echo "[INFO] Generated PostgreSQL OTel monitoring credential."

fi

###############################################################################
# STEP 7
###############################################################################

echo
echo "[STEP 7] Converge PostgreSQL OTel monitoring user"

docker exec \
    -e POSTGRES_OTEL_USER="${POSTGRES_OTEL_USER}" \
    -e POSTGRES_OTEL_PASSWORD="${POSTGRES_OTEL_PASSWORD}" \
    "${POSTGRES_CONTAINER}" \
    sh -c '
        set -eu

        psql \
            -U postgres \
            -d postgres \
            -v ON_ERROR_STOP=1 <<SQL
SELECT set_config(
    '\''platform.otel_user'\'',
    \$\$${POSTGRES_OTEL_USER}\$\$,
    false
);

SELECT set_config(
    '\''platform.otel_password'\'',
    \$\$${POSTGRES_OTEL_PASSWORD}\$\$,
    false
);

DO \$\$
DECLARE
    v_user text := current_setting('\''platform.otel_user'\'');
    v_password text := current_setting('\''platform.otel_password'\'');
BEGIN
    IF EXISTS (
        SELECT 1
        FROM pg_roles
        WHERE rolname = v_user
    ) THEN
        EXECUTE format(
            '\''ALTER ROLE %I LOGIN PASSWORD %L'\'',
            v_user,
            v_password
        );
    ELSE
        EXECUTE format(
            '\''CREATE ROLE %I LOGIN PASSWORD %L'\'',
            v_user,
            v_password
        );
    END IF;
END
\$\$;

GRANT pg_monitor TO "${POSTGRES_OTEL_USER}";
GRANT SELECT ON pg_stat_database TO "${POSTGRES_OTEL_USER}";
SQL
    '

echo "[PASS] PostgreSQL OTel monitoring user converged."

###############################################################################
# STEP 8
###############################################################################

echo
echo "[STEP 8] Generate PostgreSQL OTel configuration"

cat > "${POSTGRES_OTEL_CONFIG_FILE}" <<EOF
extensions:
  health_check:
    endpoint: 0.0.0.0:13133

receivers:
  postgresql:
    endpoint: ${POSTGRES_CONTAINER}:5432
    username: ${POSTGRES_OTEL_USER}
    password: \${env:POSTGRES_OTEL_PASSWORD}
    databases:
      - postgres
      - assessmentdb
    collection_interval: ${POSTGRES_OTEL_COLLECTION_INTERVAL}
    tls:
      insecure: true

processors:
  memory_limiter:
    check_interval: 1s
    limit_mib: 128
    spike_limit_mib: 32

  resource/postgresql:
    attributes:
      - key: service.name
        value: postgresql
        action: upsert

      - key: service.instance.id
        value: ${POSTGRES_CONTAINER}
        action: upsert

      - key: db.system
        value: postgresql
        action: upsert

      - key: com.splunk.source
        value: ${SPLUNK_METRICS_SOURCE}
        action: upsert

      - key: com.splunk.sourcetype
        value: ${SPLUNK_METRICS_SOURCETYPE}
        action: upsert

      - key: com.splunk.index
        value: ${SPLUNK_METRICS_INDEX}
        action: upsert

  batch:
    timeout: 5s
    send_batch_size: 64

exporters:
  splunk_hec/postgresql_metrics:
    endpoint: https://${SPLUNK_CONTAINER}:8088/services/collector
    token: \${env:SPLUNK_HEC_TOKEN}
    source: ${SPLUNK_METRICS_SOURCE}
    sourcetype: ${SPLUNK_METRICS_SOURCETYPE}
    index: ${SPLUNK_METRICS_INDEX}
    timeout: 10s

    tls:
      insecure_skip_verify: true

    retry_on_failure:
      enabled: true
      initial_interval: 5s
      max_interval: 30s
      max_elapsed_time: 0s

    sending_queue:
      enabled: true
      num_consumers: 2
      queue_size: 1000

service:
  extensions:
    - health_check

  pipelines:
    metrics/postgresql:
      receivers:
        - postgresql

      processors:
        - memory_limiter
        - resource/postgresql
        - batch

      exporters:
        - splunk_hec/postgresql_metrics
EOF

chmod 600 "${POSTGRES_OTEL_CONFIG_FILE}"

echo "[PASS] PostgreSQL OTel configuration generated:"
echo "       ${POSTGRES_OTEL_CONFIG_FILE}"

###############################################################################
# STEP 9
###############################################################################

echo
echo "[STEP 9] Converge PostgreSQL OTel collector"

docker rm -f \
    "${OTEL_COLLECTOR_CONTAINER}" >/dev/null 2>&1 || true

docker run -d \
    --name "${OTEL_COLLECTOR_CONTAINER}" \
    --network assessment-net \
    -e POSTGRES_OTEL_PASSWORD="${POSTGRES_OTEL_PASSWORD}" \
    -e SPLUNK_HEC_TOKEN="${SPLUNK_HEC_TOKEN}" \
    -v "${POSTGRES_OTEL_CONFIG_FILE}:/etc/otel/config.yaml:ro" \
    -v "${POSTGRES_OTEL_STORAGE}:/var/lib/otel" \
    "${OTEL_IMAGE}" \
    --config=/etc/otel/config.yaml

echo "[PASS] PostgreSQL OTel collector started."

###############################################################################
# STEP 10
###############################################################################

echo
echo "[STEP 10] Validate PostgreSQL OTel collector"

sleep 5

OTEL_STATUS="$(
    docker inspect \
        --format '{{.State.Status}}' \
        "${OTEL_COLLECTOR_CONTAINER}" \
        2>/dev/null || true
)"

if [[ "${OTEL_STATUS}" != "running" ]]; then
    echo "[ERROR] PostgreSQL OTel collector is not running."
    echo
    docker logs "${OTEL_COLLECTOR_CONTAINER}" 2>&1 || true
    exit 1
fi

echo "[PASS] PostgreSQL OTel collector running."

###############################################################################
# STEP 11
###############################################################################

echo
echo "[STEP 11] Validate PostgreSQL OTel startup"

OTEL_LOGS="$(
    docker logs \
        --tail 150 \
        "${OTEL_COLLECTOR_CONTAINER}" \
        2>&1 || true
)"

if printf '%s\n' "${OTEL_LOGS}" |
    grep -Eqi \
    'error starting|failed to start|configuration error|cannot unmarshal|invalid configuration'; then

    echo "[ERROR] PostgreSQL OTel collector reported a startup/configuration error."
    printf '%s\n' "${OTEL_LOGS}"
    exit 1
fi

if printf '%s\n' "${OTEL_LOGS}" |
    grep -Eqi \
    'password authentication failed|authentication failed|access denied|failed to connect'; then

    echo "[ERROR] PostgreSQL OTel collector reported a PostgreSQL connection/authentication error."
    printf '%s\n' "${OTEL_LOGS}"
    exit 1
fi

echo "[PASS] PostgreSQL OTel collector startup validation passed."

###############################################################################
# STEP 12
###############################################################################

echo
echo "[STEP 12] Converge PostgreSQL Docker log collector"

docker rm -f \
    "${LOG_COLLECTOR_CONTAINER}" >/dev/null 2>&1 || true

docker run -d \
    --name "${LOG_COLLECTOR_CONTAINER}" \
    --restart unless-stopped \
    --network assessment-net \
    -v /var/run/docker.sock:/var/run/docker.sock:ro \
    -e POSTGRES_CONTAINER="${POSTGRES_CONTAINER}" \
    -e SPLUNK_HEC_TOKEN="${SPLUNK_HEC_TOKEN}" \
    -e SPLUNK_HEC_URL="https://${SPLUNK_CONTAINER}:8088/services/collector/event" \
    docker:cli \
    sh -c '
        set -eu

        apk add --no-cache curl jq >/dev/null

        echo "[INFO] PostgreSQL -> Splunk log collector starting."
        echo "[INFO] Following Docker logs for ${POSTGRES_CONTAINER}"

        docker logs \
            --follow \
            --since 1s \
            "${POSTGRES_CONTAINER}" 2>&1 |
        while IFS= read -r line; do

            [ -n "${line}" ] || continue

            payload="$(
                printf "%s" "${line}" |
                jq -Rs --arg h "${POSTGRES_CONTAINER}" \
                    "{event: ., source: \"postgres\", sourcetype: \"postgres:docker\", host: \$h, index: \"main\"}"
            )"

            response="$(
                curl \
                    -k \
                    -sS \
                    --connect-timeout 5 \
                    --max-time 15 \
                    -H "Authorization: Splunk ${SPLUNK_HEC_TOKEN}" \
                    -H "Content-Type: application/json" \
                    -d "${payload}" \
                    "${SPLUNK_HEC_URL}" 2>&1 || true
            )"

            case "${response}" in
                *"\"code\":0"*|*"\"code\": 0"*)
                    ;;
                *)
                    echo "[ERROR] Splunk HEC rejected PostgreSQL log event:"
                    echo "${response}"
                    ;;
            esac
        done
    '

echo "[PASS] PostgreSQL Docker log collector started."

###############################################################################
# STEP 13
###############################################################################

echo
echo "[STEP 13] Validate PostgreSQL Docker log collector"

sleep 3

LOG_STATUS="$(
    docker inspect \
        --format '{{.State.Status}}' \
        "${LOG_COLLECTOR_CONTAINER}" \
        2>/dev/null || true
)"

if [[ "${LOG_STATUS}" != "running" ]]; then
    echo "[ERROR] PostgreSQL Docker log collector is not running."
    docker logs "${LOG_COLLECTOR_CONTAINER}" 2>&1 || true
    exit 1
fi

echo "[PASS] PostgreSQL Docker log collector running."

###############################################################################
# STEP 14
###############################################################################

echo
echo "[STEP 14] Prove PostgreSQL logs reach Splunk"

dbplat_splunk_prove_delivery "${POSTGRES_CONTAINER}" "postgres:docker" stdout || {
    echo
    echo "===== LOG COLLECTOR ====="
    docker logs --tail 20 "${LOG_COLLECTOR_CONTAINER}" 2>&1 || true
    exit 1
}

unset POSTGRES_OTEL_PASSWORD
unset SPLUNK_HEC_TOKEN

echo
echo "=================================================="
echo " POSTGRES -> SPLUNK DOCKER OBSERVABILITY COMPLETE"
echo "=================================================="
echo
