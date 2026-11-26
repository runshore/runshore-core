#!/usr/bin/env bash
sed_inplace() { if sed --version >/dev/null 2>&1; then sed -i "$@"; else sed -i '' "$@"; fi; }  # GNU (Linux) or BSD (macOS) sed

set -Eeuo pipefail

# Force context path resolution independent of script execution location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

# Define paths to dependent automation layers in the file tree
DESTROY_SCRIPT="${ROOT_DIR}/observability/newrelic/deploy/kubernetes/destroy.sh"
BUILD_SCRIPT="${ROOT_DIR}/observability/newrelic/docker/build_image.sh"
MON_DOCKER_DIR="${ROOT_DIR}/observability/newrelic/monitor/docker"

echo "=================================================="
echo " INITIALIZING FRESH NEW RELIC REDEPLOYMENT SUITE"
echo "=================================================="

# 1. Trigger the Deletion Macro
if [ -f "${DESTROY_SCRIPT}" ]; then
    echo "==> Executing active teardown sequence..."
    bash "${DESTROY_SCRIPT}"
else
    echo "[WARN] Destroy script not found at ${DESTROY_SCRIPT}. Cleaning manually."
    docker rm -f newrelic-infra newrelic-infra-monitor \
      newrelic-mongodb-integration newrelic-mysql-integration \
      newrelic-postgres-integration >/dev/null 2>&1 || true
fi

# 2. Recompile the Master Stable Container Image
if [ -f "${BUILD_SCRIPT}" ]; then
    echo "==> Triggering clean multi-engine image compilation pass..."
    bash "${BUILD_SCRIPT}"
else
    echo "[ERROR] Master build script missing at ${BUILD_SCRIPT}!"
    exit 1
fi

# 3. Clean up the Runtime Artifact Buffer
RUNTIME_DIR="${ROOT_DIR}/observability/newrelic/runtime"
if [ -d "${RUNTIME_DIR}" ]; then
    echo "==> Resetting local runtime metrics cache storage..."
    rm -rf "${RUNTIME_DIR:?}"/*
fi

# 4. Enforce Display Name Parity to Start Fresh Timelines
ENV_FILE="${MON_DOCKER_DIR}/runtime.env"
if [ -f "${ENV_FILE}" ]; then
    echo "==> Enforcing clean display names inside runtime environment blocks..."
    # Update display parameters to register clean timelines on the cloud dashboards
    sed -i.bak 's/NRIA_DISPLAY_NAME=.*/NRIA_DISPLAY_NAME=clean-assessment-stack/g' "${ENV_FILE}" || \
    sed_inplace 's/NRIA_DISPLAY_NAME=.*/NRIA_DISPLAY_NAME=clean-assessment-stack/g' "${ENV_FILE}"
    rm -f "${ENV_FILE}.bak"
fi

echo -e "\n=================================================="
echo " WORKSPACE READY FOR REDEPLOYMENT"
echo "=================================================="
echo "Execute the commands below to launch your fresh suite:"
echo "  cd ${MON_DOCKER_DIR}"
echo "  bash deploy.sh"
echo "=================================================="

