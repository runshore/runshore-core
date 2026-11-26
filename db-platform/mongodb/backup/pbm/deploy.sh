#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

# Source the unified platform environment variables
source "${REPO_ROOT}/db-platform/mongodb/shared/env/mongodb.env"

echo
echo "=================================================="
echo " PBM AGENT DEPLOYMENT"
echo "=================================================="
echo

# Centralized safe name matching references
MONGODB_CONTAINER="${MONGODB_CONTAINER:-mongodb-assessment}"
PBM_CONTAINER="${PBM_CONTAINER:-pbm-agent}"

echo "[INFO] Validating MongoDB Core State..."
# CRITICAL FIX: Bypass global validate.sh and explicitly check only MongoDB authentication
if ! docker exec "${MONGODB_CONTAINER}" mongosh \
    -u "${MONGODB_USER}" -p "${MONGODB_PASSWORD}" \
    --authenticationDatabase admin --quiet \
    --eval 'db.adminCommand({ping:1}).ok' >/dev/null 2>&1; then
    echo "[FAIL] MongoDB is not reachable or authentication credentials failed."
    exit 1
fi
echo "[PASS] MongoDB authentication verified."

echo "[INFO] Cleaning up legacy backup agent containers..."
docker rm -f -v "${PBM_CONTAINER}" >/dev/null 2>&1 || true
echo "[INFO] Starting PBM Agent infrastructure..."
# Deploy the background daemon utilizing your pre-defined network mesh variables
docker run -d \
    --name "${PBM_CONTAINER}" \
    --hostname "${PBM_CONTAINER}" \
    --network "${DOCKER_NETWORK}" \
    --restart unless-stopped \
    -e PBM_MONGODB_URI="mongodb://${MONGODB_USER}:${MONGODB_PASSWORD}@${MONGODB_CONTAINER}:27017/?replicaSet=${MONGODB_REPLICA_SET}&authSource=admin" \
    "${PBM_IMAGE:-percona/percona-backup-mongodb:2}"

echo "[INFO] Waiting for PBM Agent thread initialization..."
COUNTER=0
until docker ps --format '{{.Names}}' | grep -qx "${PBM_CONTAINER}"; do
    sleep 1
    COUNTER=$((COUNTER + 1))
    if [[ "${COUNTER}" -eq 15 ]]; then
        echo "[FAIL] PBM Agent process failed to initialize within time budget."
        docker logs "${PBM_CONTAINER}"
        exit 1
    fi
done

echo
echo "--------------------------------------------------"
echo "PBM Agent : ${PBM_CONTAINER}"
echo "MongoDB   : ${MONGODB_CONTAINER}"
echo "Network   : ${DOCKER_NETWORK}"
echo "--------------------------------------------------"
echo
echo "[PASS] PBM Agent deployed successfully."
echo
echo "=================================================="
echo " DEPLOY COMPLETE"
echo "=================================================="

