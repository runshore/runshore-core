#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/mysql/assessment/assessment.env"

BACKUP_DIR="${ROOT_DIR}/runtime/assessments/mysql/backups/full"

rm -rf "${BACKUP_DIR}"
mkdir -p "${BACKUP_DIR}"

docker exec "${MYSQL_CONTAINER}" \
mysqldump \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
"${ASSESSMENT_DATABASE}" \
> "${BACKUP_DIR}/mysql-full-backup.sql"

BACKUP_PATH="${BACKUP_DIR}/mysql-full-backup.sql"

if [ ! -s "${BACKUP_PATH}" ]; then
    echo "ERROR: backup not found"
    exit 1
fi

echo
echo "=================================================="
echo " FULL BACKUP COMPLETE"
echo "=================================================="
echo "Backup Path : ${BACKUP_PATH}"
echo
