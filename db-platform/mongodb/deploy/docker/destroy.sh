#!/usr/bin/env bash

set -Eeuo pipefail

__DESTROY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "${__DESTROY_ROOT}/shared/lib/idempotent_destroy.sh"
stop_workload_if_present "${__DESTROY_ROOT}" mongodb docker || exit 1

###############################################################################
# MongoDB Platform Destroy
#
# Removes the local MongoDB platform runtime while deliberately preserving
# persistent MongoDB database storage outside the repository.
#
# Persistent storage:
#
#   ${MONGODB_DATA_DIR}
#
# Repository runtime:
#
#   ${RUNTIME_DIR}
#
# Properties:
#
#   - Idempotent
#   - Safe for repeated execution
#   - Persistent database data is preserved
###############################################################################

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

REPO_ROOT="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"

source "${REPO_ROOT}/db-platform/mongodb/shared/env/mongodb.env"

###############################################################################
# Banner
###############################################################################

echo
echo "=================================================="
echo " MONGODB PLATFORM DESTROY"
echo "=================================================="
echo

###############################################################################
# Persistent Storage Safety
###############################################################################

echo "[INFO] Persistent MongoDB storage:"
echo "       ${MONGODB_DATA_DIR}"

if [[ "${MONGODB_DATA_DIR}" == "${REPO_ROOT}"* ]]
then
    echo
    echo "[FAIL] MONGODB_DATA_DIR resolves inside the repository."
    echo "[FAIL] Refusing to continue because persistent database storage"
    echo "[FAIL] must remain outside the repository."
    exit 1
fi

echo "[PASS] Persistent MongoDB storage is outside the repository."

###############################################################################
# Containers
###############################################################################

echo
echo "[INFO] Removing MongoDB platform containers..."

docker rm -f \
    "${MONGODB_CONTAINER}" \
    "${PBM_CONTAINER}" \
    "${MINIO_CONTAINER}" \
    >/dev/null 2>&1 || true

echo "[PASS] Containers removed."

###############################################################################
# Volumes
###############################################################################

echo
echo "[INFO] Removing Docker volumes..."

docker volume rm \
    "${MONGODB_CONTAINER}-data" \
    minio-data \
    >/dev/null 2>&1 || true

echo "[PASS] Docker volumes removed."

###############################################################################
# Networks
###############################################################################

echo
echo "[INFO] Removing Docker network..."

docker network rm \
    "${DOCKER_NETWORK}" \
    >/dev/null 2>&1 || true

echo "[PASS] Docker network removed."

###############################################################################
# Repository Runtime
###############################################################################

echo
echo "[INFO] Removing repository-generated MongoDB runtime..."

rm -rf \
    "${RUNTIME_DIR}/tmp" \
    "${RUNTIME_DIR}/logs" \
    "${RUNTIME_DIR}/mongodb"

echo "[PASS] Repository-generated runtime removed."

###############################################################################
# Persistent Database
###############################################################################

echo
echo "[INFO] Preserving persistent MongoDB database storage:"
echo "       ${MONGODB_DATA_DIR}"

if [[ -d "${MONGODB_DATA_DIR}" ]]
then
    echo "[PASS] Persistent MongoDB storage preserved."
else
    echo "[INFO] Persistent MongoDB storage does not currently exist."
fi

###############################################################################
# Complete
###############################################################################

echo
echo "=================================================="
echo " MONGODB PLATFORM DESTROY COMPLETE"
echo "=================================================="
echo
echo "Persistent MongoDB data was NOT deleted."
echo
echo "Persistent storage:"
echo "  ${MONGODB_DATA_DIR}"
echo
echo "=================================================="
echo

exit 0
