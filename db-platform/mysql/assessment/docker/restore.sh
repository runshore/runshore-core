#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/mysql/assessment/assessment.env"

FULL_BACKUP="${ROOT_DIR}/runtime/assessments/mysql/backups/full/mysql-full-backup.sql"

if [ ! -f "${FULL_BACKUP}" ]; then
    echo "ERROR: backup not found"
    echo "${FULL_BACKUP}"
    exit 1
fi

echo
echo "=================================================="
echo " RESTORE"
echo "=================================================="
echo

bash "${ROOT_DIR}/db-platform/mysql/deploy/docker/destroy.sh"

bash "${ROOT_DIR}/db-platform/mysql/deploy/docker/deploy.sh"

until docker exec "${MYSQL_CONTAINER}" \
mysql \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
-e "select 1" >/dev/null 2>&1
do
    sleep 2
done

docker exec -i "${MYSQL_CONTAINER}" \
mysql \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
"${ASSESSMENT_DATABASE}" \
< "${FULL_BACKUP}"

echo
echo "=================================================="
echo " RESTORE COMPLETE"
echo "=================================================="
echo
