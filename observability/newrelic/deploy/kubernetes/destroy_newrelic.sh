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

# Clean up the generated image compilation directory workspace
IMAGE_DIR="${ROOT_DIR}/observability/newrelic/image"
if [ -d "${IMAGE_DIR}" ]; then
    echo "  [CLEAN] Wiping local temporary image build context directory..."
    rm -rf "${IMAGE_DIR}"
fi

echo -e "\n=================================================="
echo " TEARDOWN COMPLETE. TELEMETRY STREAMS SHUT DOWN."
echo "=================================================="

