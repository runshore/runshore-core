#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MongoDB PBM Point-In-Time Restore
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${SCRIPT_DIR}/runtime.env"

###############################################################################
# Parameters
###############################################################################

RESTORE_TIME="${1:-}"

###############################################################################

echo
echo "=================================================="
echo " MONGODB POINT-IN-TIME RECOVERY"
echo "=================================================="
echo

###############################################################################
# Validation
###############################################################################

docker ps --format '{{.Names}}' | grep -qx "${PBM_CONTAINER}" || {

    echo "[FAIL] PBM Agent is not running."

    exit 1

}

docker ps --format '{{.Names}}' | grep -qx "${MONGODB_CONTAINER}" || {

    echo "[FAIL] MongoDB is not running."

    exit 1

}

###############################################################################
# Determine Restore Time
###############################################################################

if [ -z "${RESTORE_TIME}" ]
then

    RESTORE_TIME="$(
        docker exec "${PBM_CONTAINER}" \
        pbm status |
        awk '
        /PITR chunks/ {found=1; next}
        found && /^[[:space:]]*[0-9]/ {
            print $1
            exit
        }'
    )"

fi

if [ -z "${RESTORE_TIME}" ]
then

    echo "[FAIL] No PITR restore point found."

    exit 1

fi

echo "[INFO] Restore Time : ${RESTORE_TIME}"

###############################################################################
# Display Status
###############################################################################

echo
echo "[INFO] Current PBM Status"

docker exec "${PBM_CONTAINER}" \
pbm status

###############################################################################
# Restore
###############################################################################

echo
echo "[INFO] Starting PITR restore..."

docker exec "${PBM_CONTAINER}" \
pbm restore \
--time "${RESTORE_TIME}"

###############################################################################
# Wait
###############################################################################

echo
echo "[INFO] Waiting for restore..."

while true
do

    STATUS="$(
        docker exec "${PBM_CONTAINER}" \
        pbm status
    )"

    if echo "${STATUS}" | grep -A2 "Currently running:" | grep -q "(none)"
    then
        break
    fi

    sleep 5

done

###############################################################################
# Verify Replica Set
###############################################################################

echo
echo "[INFO] Replica Set"

docker exec "${MONGODB_CONTAINER}" \
mongosh \
-u "${MONGODB_USER}" \
-p "${MONGODB_PASSWORD}" \
--authenticationDatabase "${MONGODB_AUTH_DB}" \
--quiet \
--eval '
rs.status().members.forEach(function(m){
    print(m.name + " : " + m.stateStr)
})
'

###############################################################################
# Final Status
###############################################################################

echo
echo "[INFO] PBM Status"

docker exec "${PBM_CONTAINER}" \
pbm status

###############################################################################
# Summary
###############################################################################

echo
echo "--------------------------------------------------"
echo "Restore Time : ${RESTORE_TIME}"
echo "--------------------------------------------------"

echo
echo "[PASS] Point-In-Time Restore completed successfully."

echo
echo "=================================================="
echo " PITR COMPLETE"
echo "=================================================="
echo
