#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Directories
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

IMAGE_DIR="${ROOT_DIR}/observability/newrelic/image"
IMAGE_NAME="${NEWRELIC_IMAGE:-dbplat/newrelic-assessment:stable}"
IMAGE_ARCHIVE="${ROOT_DIR}/runtime/images/newrelic-assessment-stable.tar"

###############################################################################
# Build configuration
###############################################################################

# These defaults are used only to generate the local assessment integration
# configuration bundled into the New Relic assessment image.
#
# They may be overridden by the caller before running this script.
#
# NOTE:
# Credentials written into generated PostgreSQL/MySQL integration
# configuration become part of the image layers and exported image archive.
# Production credentials must not be supplied to this local assessment image
# build.
#
# MongoDB no longer uses the legacy nri-mongodb integration. MongoDB metrics
# are collected through the runtime Percona MongoDB exporter and scraped by
# nri-prometheus. Therefore no MongoDB credential is embedded in this image.

: "${NEWRELIC_POSTGRES_MONITOR_PASSWORD:=NewRelicPass123}"
: "${NEWRELIC_MYSQL_MONITOR_PASSWORD:=NewRelicPass123}"

###############################################################################
# Preconditions
###############################################################################

command -v docker >/dev/null 2>&1 || {
    echo "[FAIL] docker is not installed or is not available in PATH."
    exit 1
}

if ! docker info >/dev/null 2>&1; then
    echo "[FAIL] Docker daemon is not available."
    exit 1
fi

###############################################################################
# Build workspace
###############################################################################

echo
echo "=================================================="
echo " NEW RELIC ASSESSMENT IMAGE BUILD"
echo "=================================================="
echo

echo "Repository : ${ROOT_DIR}"
echo "Workspace  : ${IMAGE_DIR}"
echo "Image      : ${IMAGE_NAME}"
echo "Archive    : ${IMAGE_ARCHIVE}"
echo

echo "==> Preparing clean workspace layer definitions..."

rm -rf "${IMAGE_DIR}"
mkdir -p "${IMAGE_DIR}/integrations.d"

###############################################################################
# PostgreSQL
###############################################################################

echo "==> Structuring PostgreSQL integration profiles..."

cat > "${IMAGE_DIR}/integrations.d/postgresql-config.yml" <<INNER_EOF
integrations:
  - name: nri-postgresql
    interval: 15s

    env:
      HOSTNAME: postgres-assessment
      PORT: 5432
      USERNAME: newrelic
      PASSWORD: ${NEWRELIC_POSTGRES_MONITOR_PASSWORD}
      DATABASE: assessmentdb

      ENABLE_SSL: false
      COLLECTION_LIST: '["assessmentdb"]'

      ENABLE_QUERY_MONITORING: true
      QUERY_MONITORING_RESPONSE_TIME_THRESHOLD: 500
      QUERY_MONITORING_COUNT_THRESHOLD: 50
INNER_EOF

###############################################################################
# MySQL
###############################################################################

echo "==> Structuring MySQL integration profiles..."

cat > "${IMAGE_DIR}/integrations.d/mysql-config.yml" <<INNER_EOF
integrations:
  - name: nri-mysql
    interval: 15s

    env:
      HOSTNAME: mysql-assessment
      PORT: 3306
      USERNAME: newrelic
      PASSWORD: ${NEWRELIC_MYSQL_MONITOR_PASSWORD}
INNER_EOF

###############################################################################
# MongoDB — Prometheus/OpenMetrics
###############################################################################

echo "==> Structuring MongoDB Prometheus/OpenMetrics integration..."

cat > "${IMAGE_DIR}/integrations.d/mongodb-prometheus-config.yml" <<'INNER_EOF'
integrations:
  - name: nri-prometheus
    config:
      standalone: false
      emitters: infra-sdk
      cluster_name: mongodb-assessment
      targets:
        - description: mongodb-assessment
          urls:
            - http://newrelic-mongodb-exporter:9216/metrics
      scrape_timeout: 25s
      transformations:
        - description: "MongoDB: keep only the metrics the dashboards use"
          ignore_metrics:
            - prefixes:
                - mongodb_
              except:
                - mongodb_up
                - mongodb_ss_connections
                - mongodb_ss_opcounters
                - mongodb_ss_opLatencies
                - mongodb_ss_mem_resident
                - mongodb_ss_mem_virtual
                - mongodb_ss_network_bytesIn
                - mongodb_ss_network_bytesOut
                - mongodb_ss_network_numRequests
                - mongodb_ss_asserts
                - mongodb_ss_uptime
                - mongodb_ss_globalLock_currentQueue
                - mongodb_ss_globalLock_activeClients
                - mongodb_ss_metrics_document
                - mongodb_ss_metrics_cursor_open
                - mongodb_ss_wt_cache_bytes_currently_in_the_cache
                - mongodb_ss_wt_cache_maximum_bytes_configured
                - mongodb_members_
                - mongodb_dbstats_
INNER_EOF

###############################################################################
# Dockerfile
###############################################################################

echo "==> Generating immutable universal Dockerfile base framework..."

cat > "${IMAGE_DIR}/Dockerfile" <<'INNER_EOF'
FROM newrelic/infrastructure-bundle:latest

COPY integrations.d/ /etc/newrelic-infra/integrations.d/

RUN mkdir -p /etc/newrelic-infra/logging.d
INNER_EOF

###############################################################################
# Build
###############################################################################

echo "==> Initiating core Docker layer compilation pass..."

docker build \
    -t "${IMAGE_NAME}" \
    "${IMAGE_DIR}"

###############################################################################
# Verify image
###############################################################################

echo "==> Verifying built image..."

if ! docker image inspect "${IMAGE_NAME}" >/dev/null 2>&1; then
    echo "[FAIL] New Relic assessment image was not created:"
    echo "       ${IMAGE_NAME}"
    exit 1
fi

echo "[PASS] Image available: ${IMAGE_NAME}"

###############################################################################
# Verify generated integration configuration
###############################################################################

echo "==> Verifying MongoDB integration configuration..."

if [[ ! -f "${IMAGE_DIR}/integrations.d/mongodb-prometheus-config.yml" ]]; then
    echo "[FAIL] MongoDB Prometheus configuration was not generated."
    exit 1
fi

if grep -Eq 'PASSWORD|password|MONGODB_MONITOR_PASSWORD' \
    "${IMAGE_DIR}/integrations.d/mongodb-prometheus-config.yml"; then
    echo "[FAIL] MongoDB Prometheus configuration contains credential material."
    exit 1
fi

if ! grep -q 'name: nri-prometheus' \
    "${IMAGE_DIR}/integrations.d/mongodb-prometheus-config.yml"; then
    echo "[FAIL] MongoDB Prometheus integration name is missing."
    exit 1
fi

if ! grep -q 'newrelic-mongodb-exporter:9216/metrics' \
    "${IMAGE_DIR}/integrations.d/mongodb-prometheus-config.yml"; then
    echo "[FAIL] MongoDB exporter target is missing."
    exit 1
fi

echo "[PASS] MongoDB Prometheus configuration validated."

###############################################################################
# Verify image configuration
###############################################################################

echo "==> Verifying MongoDB legacy integration is absent..."

if docker run --rm \
    --entrypoint /bin/sh \
    "${IMAGE_NAME}" \
    -c 'test ! -f /etc/newrelic-infra/integrations.d/mongodb-config.yml'
then
    echo "[PASS] Legacy MongoDB configuration is absent from the image."
else
    echo "[FAIL] Legacy mongodb-config.yml is still present in the image."
    exit 1
fi

if docker run --rm \
    --entrypoint /bin/sh \
    "${IMAGE_NAME}" \
    -c 'test -f /etc/newrelic-infra/integrations.d/mongodb-prometheus-config.yml'
then
    echo "[PASS] MongoDB Prometheus configuration is present in the image."
else
    echo "[FAIL] MongoDB Prometheus configuration is missing from the image."
    exit 1
fi

###############################################################################
# Export
###############################################################################

echo "==> Exporting absolute point-in-time deployment tar package..."

mkdir -p "$(dirname "${IMAGE_ARCHIVE}")"

rm -f "${IMAGE_ARCHIVE}"

docker save \
    "${IMAGE_NAME}" \
    -o "${IMAGE_ARCHIVE}"

if [[ ! -s "${IMAGE_ARCHIVE}" ]]; then
    echo "[FAIL] Image archive was not created:"
    echo "       ${IMAGE_ARCHIVE}"
    exit 1
fi

###############################################################################
# Final verification
###############################################################################

echo
echo "===== GENERATED BUILD CONTEXT ====="

find "${IMAGE_DIR}" \
    -maxdepth 2 \
    -type f \
    -print \
    | sort

echo
echo "===== IMAGE ====="

docker image inspect "${IMAGE_NAME}" \
    --format 'Image={{index .RepoTags 0}} ID={{.Id}} Created={{.Created}}'

echo
echo "===== ARCHIVE ====="

ls -lh "${IMAGE_ARCHIVE}"

echo
echo "=================================================="
echo " NEW RELIC IMAGE BUILT SUCCESSFULLY"
echo "=================================================="
echo
# dbplat-mongo-exporter-scale: New Relic keeps only the MongoDB metrics the dashboards use (same as Kubernetes)
