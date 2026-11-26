#!/usr/bin/env bash

set -Eeuo pipefail

# Force context resolution independent of execution path locations
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

# Define targeted stack integration identifiers explicitly
DAEMON_CONTAINER="newrelic-infra"
MONITOR_CONTAINER="newrelic-infra-monitor"
MONGODB_INT_CONTAINER="newrelic-mongodb-integration"
MYSQL_INT_CONTAINER="newrelic-mysql-integration"
POSTGRES_INT_CONTAINER="newrelic-postgres-integration"

echo "=================================================="
echo " TEARING DOWN NEW RELIC OBSERVABILITY STACK"
echo "=================================================="

# 1. Terminate active container runtime environments
echo "==> Stopping and removing integration engine instances..."
for container in "${DAEMON_CONTAINER}" "${MONITOR_CONTAINER}" "${MONGODB_INT_CONTAINER}" "${MYSQL_INT_CONTAINER}" "${POSTGRES_INT_CONTAINER}"; do
    if docker ps -a --format '{{.Names}}' | grep -q "^${container}$"; then
        echo "  [PURGE] Terminating container process: ${container}"
        docker rm -f -v "${container}" >/dev/null 2>&1 || true
    else
        echo "  [INFO] Container ${container} is not present. Skipping."
    fi
done

# 2. Flush engine layer storage boundaries
echo "==> Cleaning local Docker storage allocations..."
docker volume prune -f >/dev/null 2>&1 || true
docker builder prune -f >/dev/null 2>&1 || true
echo "  [PASS] Cached volumes and anonymous layer builders flushed."

# 3. Clean up built images if necessary to avoid state drift
IMAGE_TAG="dbplat/newrelic-assessment:stable"
if docker images --format '{{.Repository}}:{{.Tag}}' | grep -q "^${IMAGE_TAG}$"; then
    echo "  [PURGE] Deleting local compiled image snapshot: ${IMAGE_TAG}"
    docker rmi "${IMAGE_TAG}" >/dev/null 2>&1 || true
fi

# 4. Clean up the generated image compilation directory workspace
IMAGE_DIR="${ROOT_DIR}/observability/newrelic/image"
if [ -d "${IMAGE_DIR}" ]; then
    echo "  [CLEAN] Wiping local temporary image build context directory..."
    rm -rf "${IMAGE_DIR}"
fi

echo -e "\n=================================================="
echo " TEARDOWN COMPLETE. TELEMETRY STREAMS SHUT DOWN."
echo "=================================================="

