#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MinIO Validation
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/db-platform/mongodb/shared/env/mongodb.env"

###############################################################################
# Configuration
###############################################################################

MINIO_CONTAINER="minio"
MC_IMAGE="${MC_IMAGE:-cgr.dev/chainguard/minio-client:latest-dev}"


source "${REPO_ROOT}/scripts/lib/minio_credentials.sh" && dbplat_minio_credentials "${REPO_ROOT}" || exit 1
MINIO_BUCKET="mongodb-backups"

echo
echo "=================================================="
echo " MINIO VALIDATION"
echo "=================================================="
echo

###############################################################################
# Container
###############################################################################

docker ps --format '{{.Names}}' | grep -qx "${MINIO_CONTAINER}" || {
    echo "[FAIL] MinIO container is not running."
    exit 1
}

echo "[PASS] Container Running"

###############################################################################
# Health
###############################################################################

curl -fs http://localhost:9000/minio/health/live >/dev/null
echo "[PASS] Health Endpoint"

###############################################################################
# Bucket
###############################################################################

# CRITICAL FIX: Adding -i and quoting 'EOF' keeps the text raw inside the container
docker run -i --rm \
    --network "${DOCKER_NETWORK}" \
    -e MINIO_ROOT_USER -e MINIO_ROOT_PASSWORD \
    --entrypoint /bin/sh \
    "${MC_IMAGE}" << 'EOF'
set -e
mc alias set local http://minio:9000 "$MINIO_ROOT_USER" "$MINIO_ROOT_PASSWORD" >/dev/null
mc ls local/mongodb-backups >/dev/null
EOF

echo "[PASS] Bucket Exists"

###############################################################################
# Server
###############################################################################

docker run -i --rm \
    --network "${DOCKER_NETWORK}" \
    -e MINIO_ROOT_USER -e MINIO_ROOT_PASSWORD \
    --entrypoint /bin/sh \
    "${MC_IMAGE}" << 'EOF'
set -e
mc alias set local http://minio:9000 "$MINIO_ROOT_USER" "$MINIO_ROOT_PASSWORD" >/dev/null
mc admin info local >/dev/null
EOF

echo "[PASS] Server Reachable"

###############################################################################
# Summary
###############################################################################

echo
echo "--------------------------------------------------"
echo "Container : ${MINIO_CONTAINER}"
echo "Bucket    : ${MINIO_BUCKET}"
echo "Endpoint  : http://localhost:9000"
echo "Console   : http://localhost:9001"
echo "--------------------------------------------------"

echo
echo "=================================================="
echo " VALIDATION COMPLETE"
echo "=================================================="
echo

