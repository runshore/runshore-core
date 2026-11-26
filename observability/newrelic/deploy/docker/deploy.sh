#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Paths
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
NEWRELIC_ENV="${ROOT_DIR}/shared/env/newrelic.env"
RUNTIME_ENV="${SCRIPT_DIR}/runtime.env"
DOCKER_NETWORK_LIB="${ROOT_DIR}/shared/lib/docker_network.sh"

###############################################################################
# Required repository configuration
###############################################################################

[[ -f "${PLATFORM_ENV}" ]] || {
    echo "[FAIL] Missing platform environment: ${PLATFORM_ENV}"
    exit 1
}

[[ -f "${NEWRELIC_ENV}" ]] || {
    echo "[FAIL] Missing New Relic environment: ${NEWRELIC_ENV}"
    exit 1
}

[[ -f "${RUNTIME_ENV}" ]] || {
    echo "[FAIL] Missing New Relic Docker runtime: ${RUNTIME_ENV}"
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
source "${RUNTIME_ENV}"

# shellcheck disable=SC1090
source "${DOCKER_NETWORK_LIB}"

###############################################################################
# Required values
###############################################################################

: "${NEWRELIC_CONTAINER:?NEWRELIC_CONTAINER is not defined in runtime.env}"
# New Relic licence key: one shared lookup (ADMIN, setup, settings files)
# shellcheck disable=SC1090
source "${ROOT_DIR}/observability/newrelic/lib/licence.sh"
dbplat_newrelic_licence || exit 1   # dbplat-newrelic-licence-shared

NEWRELIC_IMAGE="${NEWRELIC_IMAGE:-dbplat/newrelic-assessment:stable}"

###############################################################################
# Docker preflight
###############################################################################

echo
echo "=================================================="
echo " NEW RELIC PLATFORM DEPLOYMENT"
echo "=================================================="
echo

echo "Container : ${NEWRELIC_CONTAINER}"
echo "Image     : ${NEWRELIC_IMAGE}"
echo

if ! command -v docker >/dev/null 2>&1; then
    echo "[FAIL] Docker CLI is not available."
    exit 1
fi

if ! docker info >/dev/null 2>&1; then
    echo "[FAIL] Docker daemon is not available."
    exit 1
fi

###############################################################################
# Shared Docker network
###############################################################################

echo "[INFO] Ensuring assessment network..."
ensure_assessment_network

###############################################################################
# Image validation
###############################################################################

# >>> dbplat-newrelic-build-if-missing >>>
# The assessment image is built from the repository the first time New Relic is
# deployed (nothing to download by hand; same approach as the Sybase image).
if ! docker image inspect "${NEWRELIC_IMAGE}" >/dev/null 2>&1; then
    echo "[INFO] New Relic assessment image not found -- building it now"
    echo "       (first deploy only; downloads the New Relic agent, a few minutes)."
    NEWRELIC_IMAGE="${NEWRELIC_IMAGE}" bash "${SCRIPT_DIR}/build_image.sh" || {
        echo "[FAIL] Building the New Relic assessment image failed (see above)."
        exit 1
    }
    docker image inspect "${NEWRELIC_IMAGE}" >/dev/null 2>&1 || {
        echo "[FAIL] New Relic assessment image still not available: ${NEWRELIC_IMAGE}"
        exit 1
    }
fi
# <<< dbplat-newrelic-build-if-missing <<<

###############################################################################
# Replace existing runtime
###############################################################################

echo "[INFO] Removing existing New Relic container..."
docker rm -f -v "${NEWRELIC_CONTAINER}" >/dev/null 2>&1 || true

###############################################################################
# Deploy
###############################################################################

echo "[INFO] Starting New Relic Infrastructure agent..."

docker run -d \
    --name "${NEWRELIC_CONTAINER}" \
    --hostname "${NEWRELIC_CONTAINER}" \
    --network assessment-net \
    --cap-add SYS_PTRACE \
    --privileged \
    --pid host \
    -v /proc:/host/proc:ro \
    -v /sys:/host/sys:ro \
    -v /etc:/host/etc:ro \
    -v /var/run/docker.sock:/var/run/docker.sock:ro \
    --entrypoint /bin/sh \
    -e TINI_SUBREAPER=1 \
    -e NRIA_LICENSE_KEY="${NRIA_LICENSE_KEY}" \
    -e NRIA_METRICS_STORAGE_SAMPLE_RATE="-1" \
    "${NEWRELIC_IMAGE}" \
    -c "exec /usr/bin/newrelic-infra"

###############################################################################
# Validation
###############################################################################

echo
echo "[INFO] Validating New Relic platform..."

bash "${SCRIPT_DIR}/validate.sh"

echo
echo "[INFO] Dashboards (one per database; needs the New Relic User API key in ADMIN)"
# dbplat-nr-dashboards
bash "${SCRIPT_DIR}/../../dashboards/install_dashboards.sh" || echo "[WARN] New Relic dashboards not installed"
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/ship_results.sh" || echo "[WARN] test results not sent"   # dbplat-results-ship

echo
echo "=================================================="
echo " NEW RELIC DEPLOYED"
echo "=================================================="
echo
