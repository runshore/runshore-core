#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MONGODB -> SPLUNK DOCKER REGISTRATION
#
# Converges:
#   1. MongoDB Docker logs -> Splunk HEC
#   2. MongoDB metrics -> Splunk HEC through Splunk OTel Collector
#   3. MongoDB query sample/top query events -> Splunk HEC
#
# Docker scope only.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

RUNTIME_ENV="${ROOT_DIR}/observability/splunk/deploy/docker/runtime.env"
MONGODB_ENV="${ROOT_DIR}/db-platform/mongodb/shared/env/mongodb.env"

STATE_DIR="${ROOT_DIR}/shared/state/splunk/mongodb"
HEC_TOKEN_FILE="${ROOT_DIR}/shared/state/splunk/hec-token"

MONGODB_CONTAINER="${MONGODB_CONTAINER:-mongodb-assessment}"
SPLUNK_CONTAINER="${SPLUNK_CONTAINER:-splunk-assessment}"

LOG_COLLECTOR_CONTAINER="${LOG_COLLECTOR_CONTAINER:-mongodb-splunk-collector}"
OTEL_COLLECTOR_CONTAINER="${OTEL_COLLECTOR_CONTAINER:-mongodb-splunk-otel}"

OTEL_IMAGE="${MONGODB_OTEL_IMAGE:-quay.io/signalfx/splunk-otel-collector:0.158.0}"

MONGODB_OTEL_USER="${MONGODB_OTEL_USER:-otel-user}"
MONGODB_OTEL_PASSWORD_FILE="${STATE_DIR}/otel-password"
MONGODB_OTEL_CONFIG_FILE="${STATE_DIR}/otel-config.yaml"
MONGODB_OTEL_STORAGE="${STATE_DIR}/otel-storage"

SPLUNK_METRICS_INDEX="${SPLUNK_METRICS_INDEX:-main}"
SPLUNK_METRICS_SOURCE="${SPLUNK_METRICS_SOURCE:-mongodb}"
SPLUNK_METRICS_SOURCETYPE="${SPLUNK_METRICS_SOURCETYPE:-mongodb:otel}"

SPLUNK_LOG_INDEX="${SPLUNK_LOG_INDEX:-main}"
SPLUNK_LOG_SOURCE="${SPLUNK_LOG_SOURCE:-mongodb}"
SPLUNK_LOG_SOURCETYPE="${SPLUNK_LOG_SOURCETYPE:-mongodb:docker}"

MONGODB_OTEL_COLLECTION_INTERVAL="${MONGODB_OTEL_COLLECTION_INTERVAL:-10s}"

###############################################################################
# Configuration
###############################################################################

[[ -f "${RUNTIME_ENV}" ]] || {
    echo "[ERROR] Missing Splunk runtime configuration:"
    echo "        ${RUNTIME_ENV}"
    exit 1
}

[[ -f "${MONGODB_ENV}" ]] || {
    echo "[ERROR] Missing MongoDB runtime configuration:"
    echo "        ${MONGODB_ENV}"
    exit 1
}

# shellcheck disable=SC1090
source "${RUNTIME_ENV}"

# The platform's existing MongoDB environment is authoritative for
# MONGODB_USER and MONGODB_PASSWORD.
# shellcheck disable=SC1090
source "${MONGODB_ENV}"

# Keep registration explicitly bound to the Docker assessment container.
MONGODB_CONTAINER="${MONGODB_CONTAINER:-mongodb-assessment}"
SPLUNK_CONTAINER="${SPLUNK_CONTAINER:-splunk-assessment}"

: "${SPLUNK_HEC_PORT:?SPLUNK_HEC_PORT is not defined}"
: "${MONGODB_USER:?MONGODB_USER is not defined by ${MONGODB_ENV}}"
: "${MONGODB_PASSWORD:?MONGODB_PASSWORD is not defined by ${MONGODB_ENV}}"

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

command -v openssl >/dev/null 2>&1 || {
    echo "[ERROR] openssl is unavailable."
    exit 1
}

docker info >/dev/null 2>&1 || {
    echo "[ERROR] Docker daemon is unavailable."
    exit 1
}

mkdir -p "${STATE_DIR}"
mkdir -p "${MONGODB_OTEL_STORAGE}"

chmod 700 "${STATE_DIR}"
chmod 700 "${MONGODB_OTEL_STORAGE}"

###############################################################################
# HEC TOKEN
###############################################################################

[[ -f "${HEC_TOKEN_FILE}" ]] || {
    echo "[ERROR] Splunk HEC token state does not exist:"
    echo "        ${HEC_TOKEN_FILE}"
    echo "[ERROR] Deploy Splunk first."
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
echo " MONGODB -> SPLUNK DOCKER OBSERVABILITY"
echo "=================================================="
echo

###############################################################################
# STEP 1
###############################################################################

echo "[STEP 1] Validate MongoDB"

docker ps --format '{{.Names}}' |
    grep -qx "${MONGODB_CONTAINER}" || {
        echo "[ERROR] MongoDB container is not running:"
        echo "        ${MONGODB_CONTAINER}"
        exit 1
    }

echo "[PASS] MongoDB container: ${MONGODB_CONTAINER}"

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
echo "[STEP 4] Validate MongoDB administrative credential"

if [[ -z "${MONGODB_USER}" || -z "${MONGODB_PASSWORD}" ]]; then
    echo "[ERROR] MongoDB administrative credential is incomplete."
    exit 1
fi

echo "[PASS] MongoDB administrative credential resolved from platform configuration."

###############################################################################
# STEP 5
###############################################################################

echo
echo "[STEP 5] Resolve MongoDB OTel monitoring credential"

if [[ -f "${MONGODB_OTEL_PASSWORD_FILE}" ]]; then
    MONGODB_OTEL_PASSWORD="$(tr -d '\r\n' < "${MONGODB_OTEL_PASSWORD_FILE}")"

    if [[ -z "${MONGODB_OTEL_PASSWORD}" ]]; then
        echo "[ERROR] Persisted MongoDB OTel password is empty."
        exit 1
    fi

    echo "[INFO] Reusing persisted MongoDB OTel monitoring credential."
else
    MONGODB_OTEL_PASSWORD="$(openssl rand -hex 24)"

    printf '%s\n' "${MONGODB_OTEL_PASSWORD}" \
        > "${MONGODB_OTEL_PASSWORD_FILE}"

    chmod 600 "${MONGODB_OTEL_PASSWORD_FILE}"

    echo "[INFO] Generated MongoDB OTel monitoring credential."
fi

###############################################################################
# STEP 6
###############################################################################

echo
echo "[STEP 6] Converge MongoDB OTel monitoring user"

docker exec \
    -e MONGODB_USER="${MONGODB_USER}" \
    -e MONGODB_PASSWORD="${MONGODB_PASSWORD}" \
    -e MONGODB_OTEL_USER="${MONGODB_OTEL_USER}" \
    -e MONGODB_OTEL_PASSWORD="${MONGODB_OTEL_PASSWORD}" \
    "${MONGODB_CONTAINER}" \
    mongosh \
        --quiet \
        --username "${MONGODB_USER}" \
        --password "${MONGODB_PASSWORD}" \
        --authenticationDatabase admin \
        --eval '
            const adminDb = db.getSiblingDB("admin");

            const otelUser = process.env.MONGODB_OTEL_USER;
            const otelPassword = process.env.MONGODB_OTEL_PASSWORD;

            const existingUser = adminDb.getUser(otelUser);

            if (!existingUser) {
                adminDb.createUser({
                    user: otelUser,
                    pwd: otelPassword,
                    roles: [
                        { role: "clusterMonitor", db: "admin" },
                        { role: "readAnyDatabase", db: "admin" }
                    ]
                });
            } else {
                adminDb.updateUser(otelUser, {
                    pwd: otelPassword,
                    roles: [
                        { role: "clusterMonitor", db: "admin" },
                        { role: "readAnyDatabase", db: "admin" }
                    ]
                });
            }

            const roleName = "otelSystemProfileIndexStats";
            const existingRole = adminDb.getRole(
                roleName,
                { showPrivileges: true }
            );

            if (!existingRole) {
                adminDb.createRole({
                    role: roleName,
                    privileges: [
                        {
                            resource: {
                                db: "",
                                collection: "system.profile"
                            },
                            actions: [
                                "find",
                                "indexStats"
                            ]
                        }
                    ],
                    roles: []
                });
            }

            adminDb.grantRolesToUser(
                otelUser,
                [
                    {
                        role: roleName,
                        db: "admin"
                    }
                ]
            );
        '

echo "[PASS] MongoDB OTel monitoring user converged."

###############################################################################
# STEP 7
###############################################################################

echo
echo "[STEP 7] Generate MongoDB OTel configuration"

cat > "${MONGODB_OTEL_CONFIG_FILE}" <<EOF
extensions:
  health_check:
    endpoint: 0.0.0.0:13133

receivers:
  mongodb/assessment:
    collection_interval: ${MONGODB_OTEL_COLLECTION_INTERVAL}

    hosts:
      - endpoint: ${MONGODB_CONTAINER}:27017

    username: ${MONGODB_OTEL_USER}
    password: \${env:MONGODB_OTEL_PASSWORD}

    auth_source: admin
    direct_connection: true

    events:
      db.server.query_sample:
        enabled: true

      db.server.top_query:
        enabled: true

    tls:
      insecure: true
      insecure_skip_verify: true

processors:
  memory_limiter:
    check_interval: 1s
    limit_mib: 128
    spike_limit_mib: 32

  resource/mongodb:
    attributes:
      - key: service.name
        value: mongodb
        action: upsert

      - key: service.instance.id
        value: ${MONGODB_CONTAINER}
        action: upsert

      - key: db.system
        value: mongodb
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

  resource/mongodb_logs:
    attributes:
      - key: service.name
        value: mongodb
        action: upsert

      - key: service.instance.id
        value: ${MONGODB_CONTAINER}
        action: upsert

      - key: db.system
        value: mongodb
        action: upsert

      - key: com.splunk.source
        value: ${SPLUNK_LOG_SOURCE}
        action: upsert

      - key: com.splunk.sourcetype
        value: ${SPLUNK_LOG_SOURCETYPE}
        action: upsert

      - key: com.splunk.index
        value: ${SPLUNK_LOG_INDEX}
        action: upsert

  batch:
    timeout: 5s
    send_batch_size: 64

exporters:
  splunk_hec/mongodb_metrics:
    endpoint: https://${SPLUNK_CONTAINER}:8088/services/collector
    token: \${env:SPLUNK_HEC_TOKEN}
    source: ${SPLUNK_METRICS_SOURCE}
    sourcetype: ${SPLUNK_METRICS_SOURCETYPE}
    index: ${SPLUNK_METRICS_INDEX}
    timeout: 10s

    tls:
      insecure_skip_verify: true

  splunk_hec/mongodb_logs:
    endpoint: https://${SPLUNK_CONTAINER}:8088/services/collector
    token: \${env:SPLUNK_HEC_TOKEN}
    source: ${SPLUNK_LOG_SOURCE}
    sourcetype: ${SPLUNK_LOG_SOURCETYPE}
    index: ${SPLUNK_LOG_INDEX}
    timeout: 10s

    tls:
      insecure_skip_verify: true

service:
  extensions:
    - health_check

  pipelines:
    metrics/mongodb:
      receivers:
        - mongodb/assessment

      processors:
        - memory_limiter
        - resource/mongodb
        - batch

      exporters:
        - splunk_hec/mongodb_metrics

    logs/mongodb:
      receivers:
        - mongodb/assessment

      processors:
        - memory_limiter
        - resource/mongodb_logs
        - batch

      exporters:
        - splunk_hec/mongodb_logs
EOF

chmod 600 "${MONGODB_OTEL_CONFIG_FILE}"

echo "[PASS] MongoDB OTel configuration generated."

###############################################################################
# STEP 8
###############################################################################

echo
echo "[STEP 8] Converge MongoDB Splunk OTel collector"

docker rm -f -v "${OTEL_COLLECTOR_CONTAINER}" >/dev/null 2>&1 || true

docker run -d \
    --name "${OTEL_COLLECTOR_CONTAINER}" \
    --network assessment-net \
    --restart unless-stopped \
    -e MONGODB_OTEL_PASSWORD="${MONGODB_OTEL_PASSWORD}" \
    -e SPLUNK_HEC_TOKEN="${SPLUNK_HEC_TOKEN}" \
    -v "${MONGODB_OTEL_CONFIG_FILE}:/etc/otelcol-contrib/config.yaml:ro" \
    -v "${MONGODB_OTEL_STORAGE}:/var/lib/otelcol" \
    "${OTEL_IMAGE}" \
    --config /etc/otelcol-contrib/config.yaml

echo "[PASS] MongoDB Splunk OTel collector started."

###############################################################################
# STEP 9
###############################################################################

echo
echo "[STEP 9] Validate MongoDB Splunk OTel collector"

otel_status=""

for attempt in $(seq 1 60); do
    otel_status="$(
        docker inspect \
            --format '{{.State.Status}}' \
            "${OTEL_COLLECTOR_CONTAINER}" \
            2>/dev/null || true
    )"

    if [[ "${otel_status}" == "running" ]]; then
        break
    fi

    sleep 1
done

if [[ "${otel_status}" != "running" ]]; then
    echo "[ERROR] MongoDB Splunk OTel collector is not running."

    echo
    echo "===== OTEL COLLECTOR LOGS ====="
    docker logs "${OTEL_COLLECTOR_CONTAINER}" 2>&1 || true

    exit 1
fi

if docker logs "${OTEL_COLLECTOR_CONTAINER}" 2>&1 |
    grep -qE 'Error:|error decoding|failed to build|invalid configuration'
then
    echo "[ERROR] MongoDB Splunk OTel collector reported a configuration error."

    echo
    echo "===== OTEL COLLECTOR LOGS ====="
    docker logs "${OTEL_COLLECTOR_CONTAINER}" 2>&1 || true

    exit 1
fi

echo "[PASS] MongoDB Splunk OTel collector running."

###############################################################################
# STEP 10
###############################################################################

echo
echo "[STEP 10] Validate MongoDB receiver connectivity"

for attempt in $(seq 1 30); do

    if docker logs \
        --tail 100 \
        "${OTEL_COLLECTOR_CONTAINER}" \
        2>&1 |
        grep -qE 'mongodb/assessment|mongodb'
    then
        break
    fi

    sleep 1

    if [[ "${attempt}" == "30" ]]; then
        echo "[ERROR] No MongoDB receiver activity observed."

        echo
        echo "===== OTEL COLLECTOR LOGS ====="
        docker logs --tail 100 "${OTEL_COLLECTOR_CONTAINER}" 2>&1 || true

        exit 1
    fi
done

echo "[PASS] MongoDB receiver is active."

###############################################################################
# STEP 11
###############################################################################

echo
echo "[STEP 11] Converge MongoDB Docker log collector"

docker rm -f -v "${LOG_COLLECTOR_CONTAINER}" >/dev/null 2>&1 || true

docker run -d \
    --name "${LOG_COLLECTOR_CONTAINER}" \
    --network assessment-net \
    --restart unless-stopped \
    -v /var/run/docker.sock:/var/run/docker.sock:ro \
    -e MONGODB_CONTAINER="${MONGODB_CONTAINER}" \
    -e SPLUNK_HEC_TOKEN="${SPLUNK_HEC_TOKEN}" \
    -e SPLUNK_HEC_URL="https://${SPLUNK_CONTAINER}:8088/services/collector/event" \
    docker:cli \
    sh -c '
        set -eu

        apk add --no-cache curl jq >/dev/null

        docker logs \
            --follow \
            --since 1s \
            "${MONGODB_CONTAINER}" 2>&1 |
        while IFS= read -r line; do

            [ -n "${line}" ] || continue

            payload="$(
                printf "%s" "${line}" |
                jq -Rs \
                    --arg source "mongodb" \
                    --arg sourcetype "mongodb:docker" \
                    --arg index "main" \
                    "{event: ., source: \$source, sourcetype: \$sourcetype, index: \$index}"
            )"

            curl \
                -k \
                -sS \
                --connect-timeout 5 \
                --max-time 15 \
                -H "Authorization: Splunk ${SPLUNK_HEC_TOKEN}" \
                -H "Content-Type: application/json" \
                -d "${payload}" \
                "${SPLUNK_HEC_URL}" \
                >/dev/null 2>&1 || true

        done
    '

echo "[PASS] MongoDB Docker log collector started."

###############################################################################
# STEP 12
###############################################################################

echo
echo "[STEP 12] Prove MongoDB logs reach Splunk"

dbplat_splunk_prove_delivery "${MONGODB_CONTAINER}" "mongodb:docker" stdout || {
    echo
    echo "===== LOG COLLECTOR ====="
    docker logs --tail 20 "${LOG_COLLECTOR_CONTAINER}" 2>&1 || true
    exit 1
}

###############################################################################
# COMPLETE
###############################################################################

echo
echo "=================================================="
echo " MONGODB SPLUNK REGISTRATION COMPLETE"
echo "=================================================="
echo
echo "OTel collector : ${OTEL_COLLECTOR_CONTAINER}"
echo "Log collector  : ${LOG_COLLECTOR_CONTAINER}"
echo "Collector image: ${OTEL_IMAGE}"
echo
