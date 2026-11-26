#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/postgres/assessment/assessment.env"

BACKUP_DIR="${ROOT_DIR}/runtime/assessments/postgres/backups/full"

rm -rf "${BACKUP_DIR}"
mkdir -p "${BACKUP_DIR}"

docker exec "${POSTGRES_CONTAINER}" \
pg_dump -U postgres  -d "${ASSESSMENT_DATABASE}" -F p -f /tmp/postgres-full-backup.sql

docker cp "${POSTGRES_CONTAINER}:/tmp/postgres-full-backup.sql" "${BACKUP_DIR}/"

BACKUP_PATH="${BACKUP_DIR}/postgres-full-backup.sql"

if [ ! -f "${BACKUP_PATH}" ]; then
echo "ERROR: backup not found"
exit 1
fi

echo
echo "=================================================="
echo " FULL BACKUP COMPLETE"
echo "=================================================="
echo "Backup Path : ${BACKUP_PATH}"
echo

