#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MongoDB PBM Disable PITR
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${SCRIPT_DIR}/runtime.env"

###############################################################################

echo
echo "=================================================="
echo " DISABLE PBM PITR"
echo "=================================================="
echo

###############################################################################
# Validate PBM
###############################################################################

docker ps --format '{{.Names}}' | grep -qx "${PBM_CONTAINER}" || {

    echo "[FAIL] PBM Agent is not running."

    exit 1

}

###############################################################################
# Validate MongoDB
###############################################################################

docker ps --format '{{.Names}}' | grep -qx "${MONGODB_CONTAINER}" || {

    echo "[FAIL] MongoDB is not running."

    exit 1

}

###############################################################################
# Current Status
###############################################################################

echo "[INFO] Current PITR Status"

docker exec "${PBM_CONTAINER}" \
pbm status

###############################################################################
# Disable PITR
###############################################################################

echo
echo "[INFO] Disabling PITR..."

docker exec "${PBM_CONTAINER}" \
pbm config \
--set pitr.enabled=false

###############################################################################
# Wait
###############################################################################

echo
echo "[INFO] Waiting for PITR..."

for i in $(seq 1 30)
do

    if docker exec "${PBM_CONTAINER}" \
        pbm status | grep -q "Status \[OFF\]"
    then
        break
    fi

    sleep 2

done

###############################################################################
# Verify
###############################################################################

STATUS="$(
docker exec "${PBM_CONTAINER}" \
pbm status
)"

echo
echo "${STATUS}"

if echo "${STATUS}" | grep -q "Status \[OFF\]"
then
    echo
    echo "[PASS] PITR Disabled"
else
    echo
    echo "[FAIL] PITR failed to disable."
    exit 1
fi

###############################################################################
# Configuration
###############################################################################

echo
echo "[INFO] PBM Configuration"

docker exec "${PBM_CONTAINER}" \
pbm config

###############################################################################
# Summary
###############################################################################

echo
echo "--------------------------------------------------"
echo "Replica Set : ${MONGODB_REPLICA_SET}"
echo "PBM Agent   : ${PBM_CONTAINER}"
echo "PITR        : DISABLED"
echo "--------------------------------------------------"

echo
echo "=================================================="
echo " PITR DISABLE COMPLETE"
echo "=================================================="
echo
