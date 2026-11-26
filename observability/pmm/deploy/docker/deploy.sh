#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
SETTINGS_ENV="${ROOT_DIR}/platform/env/settings.env"
RUNTIME_ENV="${ROOT_DIR}/observability/pmm/deploy/docker/runtime.env"

[ -f "${PLATFORM_ENV}" ] && source "${PLATFORM_ENV}"

if [ -f "${SETTINGS_ENV}" ]; then
    set -a
    source "${SETTINGS_ENV}"
    set +a
fi

source "${RUNTIME_ENV}"

echo
echo "=================================================="
echo " PMM PLATFORM DEPLOYMENT"
echo "=================================================="
echo

echo "[INFO] Removing existing PMM server..."
docker rm -f -v "${PMM_CONTAINER}" >/dev/null 2>&1 || true

echo "[INFO] Starting PMM server..."
docker run -d \
    --network assessment-net \
    --name "${PMM_CONTAINER}" \
    -p "${PMM_PORT}:8443" \
    "${PMM_IMAGE}"

echo
echo "[INFO] Waiting for PMM server..."
bash "${SCRIPT_DIR}/validate.sh"

echo
echo "[INFO] Deploying PMM client..."
bash "${ROOT_DIR}/observability/pmm/registration/client/deploy.sh"

echo
echo "[INFO] Validating PMM client..."
bash "${ROOT_DIR}/observability/pmm/registration/client/validate.sh"

echo
echo "=================================================="
echo " PMM DEPLOYED"
echo "=================================================="
echo

# >>> dbplat-pmm-dashboards >>>
echo "[STEP 7d] Create the Database Assessment Overview dashboard"
SCOPE="${SCOPE:-docker}" bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/dashboards/provision.sh" || echo "[WARN] Dashboard not created"
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/ship_results.sh" || echo "[WARN] test results not sent"   # dbplat-results-ship
# <<< dbplat-pmm-dashboards <<<
