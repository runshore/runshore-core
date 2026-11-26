#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MongoDB Assessment - Failure Simulation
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
echo " MONGODB FAILURE SIMULATION"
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
# Baseline
###############################################################################

echo "[INFO] Baseline"

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval "
db=db.getSiblingDB('${ASSESSMENT_DB}');
db.${COLLECTION}.find(
    {order_id:{\$in:[5001,5002,5003]}},
    {_id:0}
).sort({order_id:1}).forEach(printjson);
"

###############################################################################
# Simulate Corruption
###############################################################################

echo
echo "[INFO] Updating Order 5001..."

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval "
db=db.getSiblingDB('${ASSESSMENT_DB}');
db.${COLLECTION}.updateOne(
    {order_id:5001},
    {\$set:{
        status:'CORRUPTED',
        price:999999,
        product:'CORRUPTED'
    }}
);
"

echo "[INFO] Deleting Order 5002..."

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval "
db=db.getSiblingDB('${ASSESSMENT_DB}');
db.${COLLECTION}.deleteOne(
    {order_id:5002}
);
"

echo "[INFO] Inserting Invalid Order..."

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval "
db=db.getSiblingDB('${ASSESSMENT_DB}');
db.${COLLECTION}.insertOne({

    order_id:999999,

    customer_id:999999,

    customer:'Failure Simulation',

    product:'Invalid Record',

    quantity:999,

    price:999999,

    status:'INVALID',

    region:'TEST',

    order_date:new Date()

});
"

###############################################################################
# Validation
###############################################################################

echo
echo "[INFO] Dataset After Failure"

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval "
db=db.getSiblingDB('${ASSESSMENT_DB}');
db.${COLLECTION}.find(
    {},
    {_id:0}
).sort({order_id:1}).forEach(printjson);
"

###############################################################################
# Summary
###############################################################################

echo
echo "--------------------------------------------------"
echo "Order 5001 : Corrupted"
echo "Order 5002 : Deleted"
echo "Order 999999 : Inserted"
echo "--------------------------------------------------"

echo
echo "[PASS] Failure simulation completed."

echo
echo "=================================================="
echo " FAILURE COMPLETE"
echo "=================================================="
echo
