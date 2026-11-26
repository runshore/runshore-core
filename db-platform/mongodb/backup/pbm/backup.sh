#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../..")" && pwd

source "${ROOT_DIR}/db-platform/mongodb/assessment/assessment.env"
source "${ROOT_DIR}/db-platform/mongodb/assessment/state.sh"

echo
echo "=================================================="
echo " MONGODB BACKUP"
echo "=================================================="
echo

PBM_CONTAINER="${PBM_CONTAINER:-pbm-agent}"

echo "[INFO] Commencing logical backup snapshot sequence..."
BACKUP_OUTPUT="$(docker exec "${PBM_CONTAINER}" pbm backup --wait)"
echo "${BACKUP_OUTPUT}"

BACKUP_NAME="$(echo "${BACKUP_OUTPUT}" | sed -n 's/.*Backup "\([^"]*\)".*/\1/p' | tail -1)"
if [[ -z "${BACKUP_NAME}" ]]; then
    echo "ERROR: Unable to determine completed backup string mapping name."
    exit 1
fi

BACKUP_TIME="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
state_set backup.name "${BACKUP_NAME}"
state_set backup.time "${BACKUP_TIME}"

echo
echo "=================================================="
echo " BACKUP COMPLETE"
echo "=================================================="

