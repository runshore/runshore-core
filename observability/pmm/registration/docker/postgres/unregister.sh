#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

source "${SCRIPT_DIR}/runtime.env"

echo
echo "=================================================="
echo " POSTGRESQL PMM3 UNREGISTRATION"
echo "=================================================="
echo

docker exec "${PMM_CLIENT_CONTAINER}" \
pmm-admin remove postgresql "${POSTGRES_SERVICE_NAME}" \
|| true

sleep 5

docker exec "${PMM_CLIENT_CONTAINER}" \
pmm-admin list

echo
echo "=================================================="
echo " POSTGRESQL PMM3 REGISTRATION REMOVED"
echo "=================================================="
echo
