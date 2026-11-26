#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "${SCRIPT_DIR}/runtime.env"


echo
echo "=================================================="
echo " PMM CLIENT"
echo "=================================================="
echo
# >>> dbplat-pmm-client-ensure >>>
PMM_CLIENT_DIR="$(cd "${SCRIPT_DIR}/../../client" && pwd)"
_dbplat_client_name="$(bash -c '. "$1/runtime.env" >/dev/null 2>&1; printf %s "${PMM_CLIENT_CONTAINER:-pmm-client}"' _ "${PMM_CLIENT_DIR}")"
if docker inspect -f '{{.State.Running}}' "${_dbplat_client_name}" 2>/dev/null | grep -q true; then
    echo "[OK] PMM client already running -- kept (other databases stay registered)"
else
    bash "${PMM_CLIENT_DIR}/deploy.sh"
fi
# <<< dbplat-pmm-client-ensure <<<
# >>> dbplat-pmm-client-ensure-validate >>>
bash "${PMM_CLIENT_DIR}/validate.sh"
# <<< dbplat-pmm-client-ensure-validate <<<

echo
echo "=================================================="
echo " MONGODB REGISTRATION"
echo "=================================================="
echo

docker exec "${PMM_CLIENT_CONTAINER}" \
    pmm-admin remove mongodb "${MONGODB_SERVICE_NAME}" \
    >/dev/null 2>&1 || true

docker exec "${PMM_CLIENT_CONTAINER}" \
    pmm-admin add mongodb \
    --service-name "${MONGODB_SERVICE_NAME}" \
    --host "${MONGODB_HOST}" \
    --port "${MONGODB_PORT}" \
    --username "${MONGODB_USER}" \
    --password "${MONGODB_PASSWORD}"

echo
echo "=================================================="
echo " REGISTRATION VALIDATION"
echo "=================================================="
echo

bash "${SCRIPT_DIR}/validate.sh"

echo
echo "=================================================="
echo " MONGODB REGISTRATION COMPLETE"
echo "=================================================="
echo
