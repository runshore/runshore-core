#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Docker New Relic MongoDB Prometheus Exporter
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
NEWRELIC_ENV="${ROOT_DIR}/shared/env/newrelic.env"
DOCKER_NETWORK_LIB="${ROOT_DIR}/shared/lib/docker_network.sh"

MONGODB_CONTAINER="${MONGODB_CONTAINER:-mongodb-assessment}"
MONGODB_EXPORTER_CONTAINER="${MONGODB_EXPORTER_CONTAINER:-newrelic-mongodb-exporter}"
MONGODB_EXPORTER_IMAGE="${MONGODB_EXPORTER_IMAGE:-percona/mongodb_exporter:0.47}"

[[ -f "${PLATFORM_ENV}" ]] || {
    echo "[FAIL] Missing platform environment: ${PLATFORM_ENV}"
    exit 1
}

[[ -f "${NEWRELIC_ENV}" ]] || {
    echo "[FAIL] Missing New Relic environment: ${NEWRELIC_ENV}"
    exit 1
}

[[ -f "${DOCKER_NETWORK_LIB}" ]] || {
    echo "[FAIL] Missing Docker network library: ${DOCKER_NETWORK_LIB}"
    exit 1
}

# shellcheck disable=SC1090
source "${PLATFORM_ENV}"

# shellcheck disable=SC1090
source "${NEWRELIC_ENV}"

# shellcheck disable=SC1090
source "${DOCKER_NETWORK_LIB}"

: "${MONGODB_MONITOR_PASSWORD:?MONGODB_MONITOR_PASSWORD is not defined}"

###############################################################################
# Preconditions
###############################################################################

command -v docker >/dev/null 2>&1 || {
    echo "[FAIL] Docker CLI is not available."
    exit 1
}

docker info >/dev/null 2>&1 || {
    echo "[FAIL] Docker daemon is not available."
    exit 1
}

docker container inspect "${MONGODB_CONTAINER}" >/dev/null 2>&1 || {
    echo "[FAIL] MongoDB container is not available: ${MONGODB_CONTAINER}"
    exit 1
}

###############################################################################
# Network
###############################################################################

echo "[INFO] Ensuring assessment network..."
ensure_assessment_network

###############################################################################
# Replace existing exporter
###############################################################################

echo "[INFO] Removing existing MongoDB exporter..."
docker rm -f -v "${MONGODB_EXPORTER_CONTAINER}" >/dev/null 2>&1 || true

###############################################################################
# Deploy exporter
###############################################################################

echo "[INFO] Starting Percona MongoDB Prometheus exporter..."

docker run -d \
    --name "${MONGODB_EXPORTER_CONTAINER}" \
    --network assessment-net \
    --network-alias "${MONGODB_EXPORTER_CONTAINER}" \
    --restart unless-stopped \
    "${MONGODB_EXPORTER_IMAGE}" \
    --mongodb.uri="mongodb://newrelic_monitor:${MONGODB_MONITOR_PASSWORD}@${MONGODB_CONTAINER}:27017/admin?authSource=admin" \
    --mongodb.direct-connect \
    --collector.replicasetstatus \
    --collector.replicasetconfig \
    --collector.diagnosticdata \
    --collector.dbstats \
    --web.listen-address=":9216" \
    --log.level=info

###############################################################################
# Validation
###############################################################################

echo "[INFO] Waiting for exporter..."
for _ in {1..30}; do
    if docker run --rm \
        --network assessment-net \
        curlimages/curl:8.10.1 \
        -fsS --max-time 2 \
        "http://${MONGODB_EXPORTER_CONTAINER}:9216/metrics" \
        >/dev/null 2>&1; then
        echo "[PASS] MongoDB exporter metrics endpoint is responding."
        exit 0
    fi

    sleep 1
done

echo "[FAIL] MongoDB exporter metrics endpoint did not become ready."
docker logs --tail 100 "${MONGODB_EXPORTER_CONTAINER}" || true
exit 1
# dbplat-mongo-exporter-ss: serverStatus + dbstats collectors on (same as Kubernetes)
