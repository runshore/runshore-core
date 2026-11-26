#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MongoDB Assessment - Full Backup
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/db-platform/mongodb/shared/env/mongodb.env"

###############################################################################
# Assessment
###############################################################################

ASSESSMENT_DB="${ASSESSMENT_DB:-customer_order_assessment}"

COLLECTION="orders"

BACKUP_NAME="assessment-$(date +%Y%m%d_%H%M%S)"

###############################################################################

echo
echo "=================================================="
echo " MONGODB ASSESSMENT BACKUP"
echo "=================================================="
echo

###############################################################################
# Validation
###############################################################################

docker ps --format '{{.Names}}' | grep -qx "${MONGODB_CONTAINER}" || {

    echo "[FAIL] MongoDB container not running."

    exit 1

}

docker ps --format '{{.Names}}' | grep -qx "${PBM_CONTAINER}" || {

    echo "[FAIL] PBM Agent not running."

    exit 1

}

###############################################################################
# Display Dataset
###############################################################################

COUNT=$(
docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval "
db=db.getSiblingDB('${ASSESSMENT_DB}');
db.${COLLECTION}.countDocuments();
"
)

echo "[INFO] Documents before backup : ${COUNT}"

###############################################################################
# Execute Backup
###############################################################################

echo
echo "[INFO] Starting PBM backup..."
BACKUP_OUTPUT="$(
docker exec "${PBM_CONTAINER}" \
pbm backup \
    --wait
)"

###############################################################################
# Wait
###############################################################################

echo
echo "[INFO] Waiting for backup..."

while true
do

STATUS="$(docker exec "${PBM_CONTAINER}" pbm status)"

if echo "${STATUS}" | grep -A2 "Currently running:" | grep -q "(none)"
then
    break
fi

sleep 5

done

###############################################################################
# Locate Backup
###############################################################################

LATEST="$(
docker exec "${PBM_CONTAINER}" \
pbm list |
awk '/done/{
print $1
exit
}'
)"

###############################################################################
# Verify
###############################################################################

echo
echo "[INFO] Backup Inventory"

docker exec "${PBM_CONTAINER}" \
pbm list

###############################################################################
# Evidence
###############################################################################

mkdir -p "${RUNTIME_DIR}/assessment"

docker exec "${PBM_CONTAINER}" \
pbm list \
> "${RUNTIME_DIR}/assessment/backup_inventory.txt"

###############################################################################
# Summary
###############################################################################

echo
echo "--------------------------------------------------"
echo "Assessment DB : ${ASSESSMENT_DB}"
echo "Documents     : ${COUNT}"
echo "Backup Name   : ${LATEST}"
echo "--------------------------------------------------"

echo
echo "[PASS] Assessment backup completed."

echo
echo "=================================================="
echo " BACKUP COMPLETE"
echo "=================================================="
echo
