#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MongoDB Assessment Schema
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/db-platform/mongodb/shared/env/mongodb.env"

###############################################################################
# Assessment
###############################################################################

ASSESSMENT_DB="${ASSESSMENT_DB:-customer_order_assessment}"

COLLECTION="orders"

###############################################################################

echo
echo "=================================================="
echo " MONGODB ASSESSMENT SCHEMA"
echo "=================================================="
echo

###############################################################################
# Validation
###############################################################################

docker ps --format '{{.Names}}' | grep -qx "${MONGODB_CONTAINER}" || {

    echo "[FAIL] MongoDB not running."

    exit 1

}

###############################################################################
# Drop Existing
###############################################################################

echo "[INFO] Resetting collection..."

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
# Create Collection
###############################################################################

echo "[INFO] Creating collection..."

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval "
db=db.getSiblingDB('${ASSESSMENT_DB}');
db.createCollection('${COLLECTION}');
"

###############################################################################
# Indexes
###############################################################################

echo "[INFO] Creating indexes..."

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval "
db=db.getSiblingDB('${ASSESSMENT_DB}');

db.${COLLECTION}.createIndex(
    {order_id:1},
    {unique:true,name:'pk_order_id'}
);

db.${COLLECTION}.createIndex(
    {customer_id:1},
    {name:'idx_customer'}
);

db.${COLLECTION}.createIndex(
    {order_date:1},
    {name:'idx_order_date'}
);

db.${COLLECTION}.createIndex(
    {status:1},
    {name:'idx_status'}
);

db.${COLLECTION}.createIndex(
    {product:1},
    {name:'idx_product'}
);

db.${COLLECTION}.createIndex(
    {region:1},
    {name:'idx_region'}
);
"

###############################################################################
# Validation
###############################################################################

echo
echo "[INFO] Collection"

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval "
db=db.getSiblingDB('${ASSESSMENT_DB}');
printjson(db.getCollectionInfos());
"

echo
echo "[INFO] Indexes"

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval "
db=db.getSiblingDB('${ASSESSMENT_DB}');
printjson(db.${COLLECTION}.getIndexes());
"

###############################################################################
# Summary
###############################################################################

echo
echo "--------------------------------------------------"
echo "Database   : ${ASSESSMENT_DB}"
echo "Collection : ${COLLECTION}"
echo "--------------------------------------------------"

echo
echo "[PASS] Assessment schema deployed."

echo
echo "=================================================="
echo " SCHEMA COMPLETE"
echo "=================================================="
echo
