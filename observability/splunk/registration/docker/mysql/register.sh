#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MYSQL -> SPLUNK DOCKER REGISTRATION
#
# Converges:
#   1. MySQL Docker logs -> Splunk HEC
#   2. MySQL database metrics -> Splunk HEC through Splunk OTel Collector
#
# Docker scope only.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

RUNTIME_ENV="${ROOT_DIR}/observability/splunk/deploy/docker/runtime.env"

STATE_DIR="${ROOT_DIR}/shared/state/splunk/mysql"
HEC_TOKEN_FILE="${ROOT_DIR}/shared/state/splunk/hec-token"

MYSQL_CONTAINER="${MYSQL_CONTAINER:-mysql-assessment}"
SPLUNK_CONTAINER="${SPLUNK_CONTAINER:-splunk-assessment}"

LOG_COLLECTOR_CONTAINER="${LOG_COLLECTOR_CONTAINER:-mysql-splunk-collector}"
OTEL_COLLECTOR_CONTAINER="${OTEL_COLLECTOR_CONTAINER:-mysql-splunk-otel}"

OTEL_IMAGE="${MYSQL_OTEL_IMAGE:-quay.io/signalfx/splunk-otel-collector:0.157.0}"

MYSQL_OTEL_USER="${MYSQL_OTEL_USER:-otel}"
MYSQL_OTEL_PASSWORD_FILE="${STATE_DIR}/otel-password"
MYSQL_OTEL_CONFIG_FILE="${STATE_DIR}/otel-config.yaml"
MYSQL_OTEL_STORAGE="${STATE_DIR}/otel-storage"

SPLUNK_METRICS_INDEX="${SPLUNK_METRICS_INDEX:-main}"
SPLUNK_METRICS_SOURCE="${SPLUNK_METRICS_SOURCE:-mysql}"
SPLUNK_METRICS_SOURCETYPE="${SPLUNK_METRICS_SOURCETYPE:-mysql:otel}"

MYSQL_OTEL_COLLECTION_INTERVAL="${MYSQL_OTEL_COLLECTION_INTERVAL:-10s}"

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

mkdir -p "${STATE_DIR}"
mkdir -p "${MYSQL_OTEL_STORAGE}"

chmod 700 "${STATE_DIR}"
chmod 700 "${MYSQL_OTEL_STORAGE}"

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
echo " MYSQL -> SPLUNK DOCKER OBSERVABILITY"
echo "=================================================="
echo

###############################################################################
# STEP 1
###############################################################################

echo "[STEP 1] Validate MySQL"

docker ps --format '{{.Names}}' |
    grep -qx "${MYSQL_CONTAINER}" || {
        echo "[ERROR] MySQL container is not running:"
        echo "        ${MYSQL_CONTAINER}"
        exit 1
    }

echo "[PASS] MySQL container: ${MYSQL_CONTAINER}"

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
echo "[STEP 4] Resolve MySQL administrative credential"

MYSQL_ROOT_PASSWORD="$(
    docker inspect \
        --format '{{range .Config.Env}}{{println .}}{{end}}' \
        "${MYSQL_CONTAINER}" |
    sed -n 's/^MYSQL_ROOT_PASSWORD=//p' |
    head -n 1
)"

if [[ -z "${MYSQL_ROOT_PASSWORD}" ]]; then
    echo "[ERROR] MYSQL_ROOT_PASSWORD is not available from the MySQL container."
    echo "[ERROR] Refusing to guess or use an unrelated credential."
    exit 1
fi

echo "[PASS] MySQL administrative credential resolved."

###############################################################################
# STEP 5
###############################################################################

echo
echo "[STEP 5] Resolve MySQL OTel monitoring credential"

if [[ -f "${MYSQL_OTEL_PASSWORD_FILE}" ]]; then
    MYSQL_OTEL_PASSWORD="$(tr -d '\r\n' < "${MYSQL_OTEL_PASSWORD_FILE}")"

    if [[ -z "${MYSQL_OTEL_PASSWORD}" ]]; then
        echo "[ERROR] Persisted MySQL OTel password is empty."
        exit 1
    fi

    echo "[INFO] Reusing persisted MySQL OTel monitoring credential."
else
    MYSQL_OTEL_PASSWORD="$(openssl rand -hex 24)"

    printf '%s\n' "${MYSQL_OTEL_PASSWORD}" \
        > "${MYSQL_OTEL_PASSWORD_FILE}"

    chmod 600 "${MYSQL_OTEL_PASSWORD_FILE}"

    echo "[INFO] Generated MySQL OTel monitoring credential."
fi

###############################################################################
# STEP 6
###############################################################################

echo
echo "[STEP 6] Converge MySQL OTel monitoring user"

docker exec \
    -e MYSQL_ROOT_PASSWORD="${MYSQL_ROOT_PASSWORD}" \
    -e MYSQL_OTEL_USER="${MYSQL_OTEL_USER}" \
    -e MYSQL_OTEL_PASSWORD="${MYSQL_OTEL_PASSWORD}" \
    "${MYSQL_CONTAINER}" \
    sh -c '
        set -eu

        mysql \
            -uroot \
            -p"${MYSQL_ROOT_PASSWORD}" \
            -e "
                CREATE USER IF NOT EXISTS
                    '\''${MYSQL_OTEL_USER}'\''@'\''%'\''
                    IDENTIFIED BY '\''${MYSQL_OTEL_PASSWORD}'\'';

                ALTER USER
                    '\''${MYSQL_OTEL_USER}'\''@'\''%'\''
                    IDENTIFIED BY '\''${MYSQL_OTEL_PASSWORD}'\'';

                GRANT PROCESS ON *.* TO
                    '\''${MYSQL_OTEL_USER}'\''@'\''%'\'';

                GRANT REPLICATION CLIENT ON *.* TO
                    '\''${MYSQL_OTEL_USER}'\''@'\''%'\'';

                GRANT SELECT ON performance_schema.* TO
                    '\''${MYSQL_OTEL_USER}'\''@'\''%'\'';

                FLUSH PRIVILEGES;
            "
    '

unset MYSQL_ROOT_PASSWORD

echo "[PASS] MySQL OTel monitoring user converged."

###############################################################################
# STEP 7
###############################################################################

echo
echo "[STEP 7] Generate MySQL OTel configuration"

cat > "${MYSQL_OTEL_CONFIG_FILE}" <<EOF
extensions:
  health_check:
    endpoint: 0.0.0.0:13133

receivers:
  mysql:
    endpoint: ${MYSQL_CONTAINER}:3306
    username: ${MYSQL_OTEL_USER}
    password: \${env:MYSQL_OTEL_PASSWORD}
    collection_interval: ${MYSQL_OTEL_COLLECTION_INTERVAL}

processors:
  memory_limiter:
    check_interval: 1s
    limit_mib: 128
    spike_limit_mib: 32

  resource/mysql:
    attributes:
      - key: service.name
        value: mysql
        action: upsert

      - key: service.instance.id
        value: ${MYSQL_CONTAINER}
        action: upsert

      - key: db.system
        value: mysql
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
  splunk_hec/mysql_metrics:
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
    metrics/mysql:
      receivers:
        - mysql

      processors:
        - memory_limiter
        - resource/mysql
        - batch

      exporters:
        - splunk_hec/mysql_metrics
EOF

chmod 600 "${MYSQL_OTEL_CONFIG_FILE}"

echo "[PASS] MySQL OTel configuration generated:"
echo "       ${MYSQL_OTEL_CONFIG_FILE}"

###############################################################################
# STEP 8
###############################################################################

echo
echo "[STEP 8] Converge MySQL OTel collector"

docker rm -f -v "${OTEL_COLLECTOR_CONTAINER}" >/dev/null 2>&1 || true

docker run -d \
    --name "${OTEL_COLLECTOR_CONTAINER}" \
    --network assessment-net \
    -e MYSQL_OTEL_PASSWORD="${MYSQL_OTEL_PASSWORD}" \
    -e SPLUNK_HEC_TOKEN="${SPLUNK_HEC_TOKEN}" \
    -v "${MYSQL_OTEL_CONFIG_FILE}:/etc/otel/config.yaml:ro" \
    -v "${MYSQL_OTEL_STORAGE}:/var/lib/otel" \
    "${OTEL_IMAGE}" \
    --config=/etc/otel/config.yaml

echo "[PASS] MySQL OTel collector started."

###############################################################################
# STEP 9
###############################################################################

echo
echo "[STEP 9] Validate MySQL OTel collector"

sleep 5

OTEL_STATUS="$(
    docker inspect \
        --format '{{.State.Status}}' \
        "${OTEL_COLLECTOR_CONTAINER}" \
        2>/dev/null || true
)"

if [[ "${OTEL_STATUS}" != "running" ]]; then
    echo "[ERROR] MySQL OTel collector is not running."
    echo
    echo "===== OTel collector logs ====="
    docker logs "${OTEL_COLLECTOR_CONTAINER}" 2>&1 || true
    exit 1
fi

echo "[PASS] MySQL OTel collector running."

###############################################################################
# STEP 10
###############################################################################

echo
echo "[STEP 10] Validate OTel collector startup"

OTEL_LOGS="$(
    docker logs \
        --tail 100 \
        "${OTEL_COLLECTOR_CONTAINER}" \
        2>&1 || true
)"

if printf '%s\n' "${OTEL_LOGS}" |
    grep -Eqi \
    'error starting|failed to start|configuration error|cannot unmarshal|invalid configuration'; then

    echo "[ERROR] OTel collector reported a startup/configuration error."
    echo
    printf '%s\n' "${OTEL_LOGS}"
    exit 1
fi

if printf '%s\n' "${OTEL_LOGS}" |
    grep -Eqi \
    'access denied|authentication failed|failed to connect'; then

    echo "[ERROR] OTel collector reported a MySQL connection/authentication error."
    echo
    printf '%s\n' "${OTEL_LOGS}"
    exit 1
fi

echo "[PASS] OTel collector startup validation passed."

###############################################################################
# STEP 11
###############################################################################

echo
echo "[STEP 11] Converge MySQL Docker log collector"

docker rm -f -v "${LOG_COLLECTOR_CONTAINER}" >/dev/null 2>&1 || true

docker run -d \
    --name "${LOG_COLLECTOR_CONTAINER}" \
    --restart unless-stopped \
    --network assessment-net \
    -v /var/run/docker.sock:/var/run/docker.sock:ro \
    -e MYSQL_CONTAINER="${MYSQL_CONTAINER}" \
    -e SPLUNK_HEC_TOKEN="${SPLUNK_HEC_TOKEN}" \
    -e SPLUNK_HEC_URL="https://${SPLUNK_CONTAINER}:8088/services/collector/event" \
    docker:cli \
    sh -c '
        set -eu

        apk add --no-cache curl jq >/dev/null

        echo "[INFO] MySQL -> Splunk log collector starting."
        echo "[INFO] Following Docker logs for ${MYSQL_CONTAINER}"

        docker logs \
            --follow \
            --since 1s \
            "${MYSQL_CONTAINER}" 2>&1 |
        while IFS= read -r line; do

            [ -n "${line}" ] || continue

            payload="$(
                printf "%s" "${line}" |
                jq -Rs --arg h "${MYSQL_CONTAINER}" \
                    "{event: ., source: \"mysql\", sourcetype: \"mysql:docker\", host: \$h, index: \"main\"}"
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
                *"\"code\":0"*|*"\"code\": 0"*) ;;
                *)
                    echo "[ERROR] Splunk HEC rejected MySQL log event:"
                    echo "${response}"
                    ;;
            esac
        done
    '

echo "[PASS] MySQL Docker log collector started."

###############################################################################
# STEP 12
###############################################################################

echo
echo "[STEP 12] Validate MySQL Docker log collector"

sleep 3

LOG_STATUS="$(
    docker inspect \
        --format '{{.State.Status}}' \
        "${LOG_COLLECTOR_CONTAINER}" \
        2>/dev/null || true
)"

if [[ "${LOG_STATUS}" != "running" ]]; then
    echo "[ERROR] MySQL Docker log collector is not running."
    echo
    docker logs "${LOG_COLLECTOR_CONTAINER}" 2>&1 || true
    exit 1
fi

echo "[PASS] MySQL Docker log collector running."

###############################################################################
# STEP 13
###############################################################################

echo
echo "[STEP 13] Prove MySQL logs reach Splunk"

dbplat_splunk_prove_delivery "${MYSQL_CONTAINER}" "mysql:docker" stdout || {
    echo
    echo "===== LOG COLLECTOR ====="
    docker logs --tail 20 "${LOG_COLLECTOR_CONTAINER}" 2>&1 || true
    exit 1
}

###############################################################################
# STEP 14
###############################################################################

echo
echo "[STEP 14] Final collector status"

docker ps \
    --filter "name=${LOG_COLLECTOR_CONTAINER}" \
    --filter "name=${OTEL_COLLECTOR_CONTAINER}" \
    --format 'table {{.Names}}\t{{.Status}}\t{{.Image}}'

echo
echo "=================================================="
echo " MYSQL -> SPLUNK CONVERGED"
echo "=================================================="
echo
echo "Logs    : ${LOG_COLLECTOR_CONTAINER}"
echo "Metrics : ${OTEL_COLLECTOR_CONTAINER}"
echo "OTel    : ${OTEL_IMAGE}"
echo
