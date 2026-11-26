#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MongoDB PBM Restore
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${SCRIPT_DIR}/runtime.env"

###############################################################################

BACKUP_NAME="${1:-}"

echo
echo "=================================================="
echo " MONGODB RESTORE"
echo "=================================================="
echo

###############################################################################
# Validate Containers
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
# Discover Latest Backup
###############################################################################

if [ -z "${BACKUP_NAME}" ]
then

    BACKUP_NAME="$(
        docker exec "${PBM_CONTAINER}" \
        pbm list |
        awk '
        BEGIN { found=0 }
        /^Backup snapshots:/ { found=1; next }
        found && /^PITR/ { exit }
        found && $1 ~ /^[0-9]{4}-[0-9]{2}-[0-9]{2}T/ {
            latest=$1
        }
        END {
            print latest
        }'
    )"

fi

if [ -z "${BACKUP_NAME}" ]
then
    echo "[FAIL] No backup available."
    exit 1
fi

###############################################################################
# Show Selected Backup
###############################################################################

echo "[INFO] Backup Selected"
echo
echo "    ${BACKUP_NAME}"
echo

###############################################################################
# Backup Inventory
###############################################################################

docker exec "${PBM_CONTAINER}" pbm list

###############################################################################
# Execute Restore
###############################################################################

echo
echo "[INFO] Starting restore..."

docker exec "${PBM_CONTAINER}" \
pbm restore \
--wait \
--yes \
"${BACKUP_NAME}"

###############################################################################
# Verify
###############################################################################

echo
echo "[INFO] Restore Status"

docker exec "${PBM_CONTAINER}" pbm status

###############################################################################
# Replica Set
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
print("State : " + rs.status().members[0].stateStr);
print("Version : " + db.version());
'

###############################################################################
# Summary
###############################################################################

echo
echo "--------------------------------------------------"
echo "Backup : ${BACKUP_NAME}"
echo "--------------------------------------------------"

echo
echo "[PASS] Restore completed successfully."

echo
echo "=================================================="
echo " RESTORE COMPLETE"
echo "=================================================="
echo
