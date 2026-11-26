#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MinIO Destroy
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/db-platform/mongodb/shared/env/mongodb.env"

MINIO_CONTAINER="minio"

echo
echo "=================================================="
echo " MINIO DESTROY"
echo "=================================================="
echo

docker rm -f -v "${MINIO_CONTAINER}" >/dev/null 2>&1 || true

rm -rf "${RUNTIME_DIR}/minio"

echo "[PASS] MinIO removed."

echo
echo "=================================================="
echo " DESTROY COMPLETE"
echo "=================================================="
echo
