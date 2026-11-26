#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/mongodb/shared/env/mongodb.env"

ASSESSMENT_DB="${ASSESSMENT_DB:-customer_order_assessment}"

echo
echo "=================================================="
echo " PREPARE ASSESSMENT"
echo "=================================================="
echo

###############################################################################
# VALIDATE PLATFORM
###############################################################################

for container in \
    "${MONGODB_CONTAINER}" \
    "${PBM_CONTAINER}" \
    "${MINIO_CONTAINER}"
do
    docker ps --format '{{.Names}}' |
        grep -qx "${container}" || {
            echo "[FAIL] Required container not running: ${container}"
            exit 1
        }
done

echo "[PASS] MongoDB platform containers available."

###############################################################################
# VALIDATE MONGODB
###############################################################################

docker exec "${MONGODB_CONTAINER}" \
    mongosh \
    -u "${MONGODB_USER}" \
    -p "${MONGODB_PASSWORD}" \
    --authenticationDatabase "${MONGODB_AUTH_DB}" \
    --quiet \
    --eval '
        if (db.adminCommand({ping:1}).ok !== 1) {
            quit(1);
        }
    '

echo "[PASS] MongoDB authentication verified."

###############################################################################
# VALIDATE REPLICA SET
###############################################################################

STATE="$(
docker exec "${MONGODB_CONTAINER}" \
    mongosh \
    -u "${MONGODB_USER}" \
    -p "${MONGODB_PASSWORD}" \
    --authenticationDatabase "${MONGODB_AUTH_DB}" \
    --quiet \
    --eval 'rs.status().myState' |
    tr -d '\r\n '
)"

if [[ "${STATE}" != "1" ]]
then
    echo "[FAIL] MongoDB replica set is not PRIMARY."
    exit 1
fi

echo "[PASS] MongoDB replica set PRIMARY available."

###############################################################################
# RESET ASSESSMENT DATABASE
###############################################################################

docker exec "${MONGODB_CONTAINER}" \
    mongosh \
    -u "${MONGODB_USER}" \
    -p "${MONGODB_PASSWORD}" \
    --authenticationDatabase "${MONGODB_AUTH_DB}" \
    --quiet \
    --eval "
        db = db.getSiblingDB('${ASSESSMENT_DB}');
        db.dropDatabase();
    "

###############################################################################
# ENABLE PITR
###############################################################################

docker exec "${PBM_CONTAINER}" \
    pbm config \
    --set pitr.enabled=true

docker exec "${PBM_CONTAINER}" \
    pbm config \
    --force-resync \
    >/dev/null 2>&1 || true

###############################################################################
# RESET ASSESSMENT RUNTIME
###############################################################################

rm -rf "${RUNTIME_DIR}/assessment"

mkdir -p "${RUNTIME_DIR}/assessment"

echo
echo "=================================================="
echo " ASSESSMENT DATABASE READY"
echo "=================================================="
echo
