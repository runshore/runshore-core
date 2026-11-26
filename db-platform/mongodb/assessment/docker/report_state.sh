#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MongoDB Assessment Report
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/db-platform/mongodb/shared/env/mongodb.env"

###############################################################################

ASSESSMENT_DB="${ASSESSMENT_DB:-customer_order_assessment}"

COLLECTION="orders"

REPORT_DIR="${RUNTIME_DIR}/assessment"

REPORT_FILE="${REPORT_DIR}/assessment_report.txt"

mkdir -p "${REPORT_DIR}"

###############################################################################

echo
echo "=================================================="
echo " MONGODB ASSESSMENT REPORT"
echo "=================================================="
echo

###############################################################################
# Validate
###############################################################################

docker ps --format '{{.Names}}' | grep -qx "${MONGODB_CONTAINER}" || {

    echo "[FAIL] MongoDB is not running."

    exit 1

}

###############################################################################
# Report
###############################################################################

{

echo "=================================================="
echo "MongoDB Assessment Report"
echo "=================================================="
echo

echo "Generated : $(date)"
echo

echo "MongoDB Version"
echo "----------------"

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval 'db.version()'

echo

echo "Replica Set"
echo "----------------"

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval 'print(rs.status().members[0].stateStr)'

echo

echo "PBM Status"
echo "----------------"

docker exec "${PBM_CONTAINER}" \
pbm status

echo

echo "PBM Configuration"
echo "----------------"

docker exec "${PBM_CONTAINER}" \
pbm config

echo

echo "Backups"
echo "----------------"

docker exec "${PBM_CONTAINER}" \
pbm list

echo

echo "Assessment Dataset"
echo "----------------"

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

echo

echo "Document Count"
echo "----------------"

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval "
db=db.getSiblingDB('${ASSESSMENT_DB}');
print(db.${COLLECTION}.countDocuments());
"

echo

echo "=================================================="
echo "End of Report"
echo "=================================================="

} | tee "${REPORT_FILE}"

echo
echo "[PASS] Report written to:"
echo
echo "    ${REPORT_FILE}"
echo

echo
echo "=================================================="
echo " REPORT COMPLETE"
echo "=================================================="
echo
