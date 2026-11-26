#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "${SCRIPT_DIR}/runtime.env"

echo
echo "=================================================="
echo " PMM CLIENT VALIDATION"
echo "=================================================="
echo

#
# Verify client container exists
#

if ! docker inspect "${PMM_CLIENT_CONTAINER}" >/dev/null 2>&1; then
    echo "[ERROR] PMM client container not found."
    exit 1
fi

echo "[OK] PMM client container exists."

#
# Verify client is running
#

if [ "$(docker inspect -f '{{.State.Running}}' "${PMM_CLIENT_CONTAINER}")" != "true" ]; then
    echo "[ERROR] PMM client container is not running."
    docker logs "${PMM_CLIENT_CONTAINER}" || true
    exit 1
fi

echo "[OK] PMM client container running."

#
# Wait for PMM agent
#

echo
echo "[INFO] Waiting for PMM agent to become ready..."

READY=false

for i in $(seq 1 30); do

    if docker exec "${PMM_CLIENT_CONTAINER}" \
        pmm-admin status >/dev/null 2>&1
    then
        READY=true
        break
    fi

    printf "."
    sleep 2

done

echo

if [ "${READY}" != "true" ]; then
    echo
    echo "[ERROR] PMM agent failed to become ready."
    echo
    echo "========== PMM CLIENT LOGS =========="
    docker logs "${PMM_CLIENT_CONTAINER}" || true
    echo "====================================="
    exit 1
fi

echo "[OK] PMM agent ready."

echo
docker exec "${PMM_CLIENT_CONTAINER}" \
    pmm-admin status

echo
echo "=================================================="
echo " PMM CLIENT VALIDATION COMPLETE"
echo "=================================================="
echo
