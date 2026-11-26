#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MongoDB PBM Validation
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${SCRIPT_DIR}/runtime.env"

###############################################################################

PASS=0
FAIL=0

pass() {

    echo "[PASS] $1"
    PASS=$((PASS+1))

}

fail() {

    echo "[FAIL] $1"
    FAIL=$((FAIL+1))

}

echo
echo "=================================================="
echo " PBM VALIDATION"
echo "=================================================="
echo

###############################################################################
# PBM
###############################################################################

if docker ps --format '{{.Names}}' | grep -qx "${PBM_CONTAINER}"
then
    pass "PBM Agent Running"
else
    fail "PBM Agent Running"
fi

###############################################################################
# MongoDB
###############################################################################

if docker ps --format '{{.Names}}' | grep -qx "${MONGODB_CONTAINER}"
then
    pass "MongoDB Running"
else
    fail "MongoDB Running"
fi

###############################################################################
# MinIO
###############################################################################

if docker ps --format '{{.Names}}' | grep -qx "${MINIO_CONTAINER}"
then
    pass "MinIO Running"
else
    fail "MinIO Running"
fi

###############################################################################
# Authentication
###############################################################################

if docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval 'db.adminCommand({ping:1})' >/dev/null
then
    pass "MongoDB Authentication"
else
    fail "MongoDB Authentication"
fi

###############################################################################
# Replica Set
###############################################################################

STATE="$(
docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval 'rs.status().myState'
)"

if [ "${STATE}" = "1" ]
then
    pass "Replica Set PRIMARY"
else
    fail "Replica Set PRIMARY"
fi

###############################################################################
# PBM Config
###############################################################################

if docker exec "${PBM_CONTAINER}" pbm config >/dev/null 2>&1
then
    pass "PBM Configuration"
else
    fail "PBM Configuration"
fi

###############################################################################
# PBM Status
###############################################################################

STATUS="$(docker exec "${PBM_CONTAINER}" pbm status)"

echo
echo "${STATUS}"
echo

if echo "${STATUS}" | grep -q "FAILED status"
then
    fail "PBM Status"
else
    pass "PBM Status"
fi

if echo "${STATUS}" | grep -q "Main storage"
then
    pass "Storage Configured"
else
    fail "Storage Configured"
fi

if echo "${STATUS}" | grep -q "PITR incremental backup"
then
    pass "PITR Available"
else
    fail "PITR Available"
fi

echo
echo "=================================================="
echo " VALIDATION SUMMARY"
echo "=================================================="

echo "Passed : ${PASS}"
echo "Failed : ${FAIL}"

echo

if [ "${FAIL}" -eq 0 ]
then
    echo "[PASS] PBM VALIDATION PASSED"
    exit 0
fi

echo "[FAIL] PBM VALIDATION FAILED"

exit 1
