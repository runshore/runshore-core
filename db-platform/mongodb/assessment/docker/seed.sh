#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MongoDB Assessment Seed Data
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/db-platform/mongodb/shared/env/mongodb.env"

###############################################################################
# Assessment Configuration
###############################################################################

ASSESSMENT_DB="${ASSESSMENT_DB:-customer_order_assessment}"
MONGODB_AUTH_DB="${MONGODB_AUTH_DB:-admin}"
COLLECTION="orders"

echo
echo "=================================================="
echo " MONGODB ASSESSMENT SEED"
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
# Seed Data
###############################################################################

echo "[INFO] Loading baseline customer orders..."

docker exec -i "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet <<EOF
db = db.getSiblingDB("${ASSESSMENT_DB}");
db.${COLLECTION}.insertMany([
{
    order_id:5001,
    customer_id:1001,
    customer:"Alice Smith",
    product:"Laptop",
    quantity:1,
    price:1250,
    status:"NEW",
    region:"UK",
    order_date:new Date()
},
{
    order_id:5002,
    customer_id:1002,
    customer:"Bob Jones",
    product:"Monitor",
    quantity:2,
    price:320,
    status:"NEW",
    region:"UK",
    order_date:new Date()
},
{
    order_id:5003,
    customer_id:1003,
    customer:"Charlie Brown",
    product:"Keyboard",
    quantity:5,
    price:95,
    status:"NEW",
    region:"US",
    order_date:new Date()
}
]);
EOF
###############################################################################
# Validation & String Sanitation
###############################################################################

# CRITICAL FIX: Strips all carriage returns, newlines, and space padding to deliver a true integer mapping
COUNT=$(
docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval "
db=db.getSiblingDB('${ASSESSMENT_DB}');
print(db.${COLLECTION}.countDocuments());
" | tr -d '\r\n '
)

echo "[PASS] Documents Loaded : ${COUNT}"

###############################################################################
# Display
###############################################################################

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval "
db=db.getSiblingDB('${ASSESSMENT_DB}');
db.${COLLECTION}.find({},{_id:0}).sort({order_id:1}).forEach(printjson);
"

###############################################################################
# Summary
###############################################################################

echo
echo "--------------------------------------------------"
echo "Database   : ${ASSESSMENT_DB}"
echo "Collection : ${COLLECTION}"
echo "Rows       : ${COUNT}"
echo "--------------------------------------------------"

echo
echo "[PASS] Assessment seed complete."
echo
echo "=================================================="
echo " SEED COMPLETE"
echo "=================================================="
echo

