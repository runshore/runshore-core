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
echo " PMM PLATFORM DESTROY"
echo "=================================================="
echo

#
# Destroy PMM client first
#

echo "[INFO] Destroying PMM client..."

if docker inspect pmm-client >/dev/null 2>&1; then
    bash "${ROOT_DIR}/observability/pmm/registration/client/destroy.sh"
else
    echo "[INFO] PMM client not present."
fi

#
# Destroy PMM server
#

echo
echo "[INFO] Destroying PMM server..."

docker rm -f -v "${PMM_CONTAINER}" >/dev/null 2>&1 || true

echo
echo "=================================================="
echo " PMM PLATFORM DESTROYED"
echo "=================================================="
echo
