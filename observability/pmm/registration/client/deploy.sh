#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "${SCRIPT_DIR}/runtime.env"

echo
echo "=================================================="
echo " PMM CLIENT DEPLOYMENT"
echo "=================================================="
echo

echo "[INFO] Removing existing PMM client..."
docker rm -f -v "${PMM_CLIENT_CONTAINER}" >/dev/null 2>&1 || true

echo "[INFO] Starting PMM client..."

docker run -d \
    --network assessment-net \
    --name "${PMM_CLIENT_CONTAINER}" \
    --restart unless-stopped \
    -e PMM_AGENT_SERVER_ADDRESS="${PMM_SERVER_CONTAINER}:8443" \
    -e PMM_AGENT_SERVER_USERNAME="${PMM_USERNAME}" \
    -e PMM_AGENT_SERVER_PASSWORD="${PMM_PASSWORD}" \
    -e PMM_AGENT_SERVER_INSECURE_TLS=1 \
    -e PMM_AGENT_SETUP=1 \
    -e PMM_AGENT_CONFIG_FILE=config/pmm-agent.yaml \
    percona/pmm-client:3

echo
echo "=================================================="
echo " PMM CLIENT DEPLOYED"
echo "=================================================="
echo
