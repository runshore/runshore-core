#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MongoDB Assessment Cleanup
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/db-platform/mongodb/shared/env/mongodb.env"

###############################################################################

ASSESSMENT_DB="${ASSESSMENT_DB:-customer_order_assessment}"

COLLECTION="orders"

###############################################################################

echo
echo "=================================================="
echo " MONGODB ASSESSMENT CLEANUP"
echo "=================================================="
echo

###############################################################################
# Validate MongoDB
###############################################################################

docker ps --format '{{.Names}}' | grep -qx "${MONGODB_CONTAINER}" || {

    echo "[FAIL] MongoDB container not running."

    exit 1

}

###############################################################################
# Remove Assessment Collection
###############################################################################

echo "[INFO] Removing assessment collection..."

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval "
db=db.getSiblingDB('${ASSESSMENT_DB}');
db.${COLLECTION}.drop();
"

###############################################################################
# Remove Assessment Database
###############################################################################

echo "[INFO] Dropping assessment database..."

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval "
db=db.getSiblingDB('${ASSESSMENT_DB}');
db.dropDatabase();
"

###############################################################################
# Disable PITR
###############################################################################

echo "[INFO] Disabling PITR..."

docker exec "${PBM_CONTAINER}" \
pbm config \
--set pitr.enabled=false || true

###############################################################################
# Runtime Cleanup
###############################################################################

echo "[INFO] Removing assessment runtime..."

rm -rf "${RUNTIME_DIR}/assessment"

###############################################################################
# Summary
###############################################################################

echo
echo "--------------------------------------------------"
echo "Assessment Database Removed"
echo "Assessment Runtime Removed"
echo "PITR Disabled"
echo "--------------------------------------------------"

echo
echo "[PASS] Assessment cleanup complete."

echo
echo "=================================================="
echo " CLEANUP COMPLETE"
echo "=================================================="
echo
