#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/db-platform/mongodb/shared/env/mongodb.env"

MINIO_CONTAINER="minio"
MINIO_IMAGE="${MINIO_IMAGE:-cgr.dev/chainguard/minio:latest}"
MC_IMAGE="${MC_IMAGE:-cgr.dev/chainguard/minio-client:latest-dev}"

source "${REPO_ROOT}/scripts/lib/minio_credentials.sh" && dbplat_minio_credentials "${REPO_ROOT}" || exit 1
MINIO_DATA_DIR="${RUNTIME_DIR}/minio"

echo
echo "=================================================="
echo " MINIO DEPLOYMENT WITH STRUCTURAL BUCKETS"
echo "=================================================="
echo

mkdir -p "${MINIO_DATA_DIR}"
docker network inspect "${DOCKER_NETWORK}" >/dev/null 2>&1 || docker network create "${DOCKER_NETWORK}"
docker rm -f -v "${MINIO_CONTAINER}" >/dev/null 2>&1 || true

docker run -d \
    --name "${MINIO_CONTAINER}" \
    --hostname "${MINIO_CONTAINER}" \
    --restart unless-stopped \
    --network "${DOCKER_NETWORK}" \
    -p 9000:9000 -p 9001:9001 \
    -e MINIO_ROOT_USER="${MINIO_ROOT_USER}" -e MINIO_ROOT_PASSWORD="${MINIO_ROOT_PASSWORD}" \
    -v "${MINIO_DATA_DIR}:/data" \
    "${MINIO_IMAGE}" server /data --console-address ":9001"

echo "[INFO] Waiting for MinIO core engine availability..."
until curl -fs http://localhost:9000/minio/health/live >/dev/null 2>&1; do sleep 2; done
echo "[PASS] MinIO Online"

echo "[INFO] Creating structural target backend buckets..."
# CRITICAL FIX: Adding -i and quoting 'EOF' completely bypasses the host shell expansion and entrypoint crash
docker run -i --rm --network "${DOCKER_NETWORK}" -e MINIO_ROOT_USER -e MINIO_ROOT_PASSWORD --entrypoint /bin/sh "${MC_IMAGE}" << 'EOF'
set -e
mc alias set local http://minio:9000 "$MINIO_ROOT_USER" "$MINIO_ROOT_PASSWORD"
mc mb local/mongodb-backups --ignore-existing
mc mb local/pbm --ignore-existing
mc anonymous set private local/mongodb-backups || true
mc anonymous set private local/pbm || true
EOF
echo "[PASS] MinIO storage layer provisioned successfully."

