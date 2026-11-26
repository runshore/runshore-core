#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/postgres/assessment/assessment.env"

FULL_BACKUP="${ROOT_DIR}/runtime/assessments/postgres/backups/full/postgres-full-backup.sql"

echo
echo "=================================================="
echo " RESTORE"
echo "=================================================="
echo

bash "${ROOT_DIR}/db-platform/postgres/deploy/docker/destroy.sh"

bash "${ROOT_DIR}/db-platform/postgres/deploy/docker/deploy.sh"

until docker exec "${POSTGRES_CONTAINER}" \
pg_isready \
-U postgres \
-d "${ASSESSMENT_DATABASE}" >/dev/null 2>&1
do
sleep 2
done

docker exec -i "${POSTGRES_CONTAINER}" \
psql \
-U postgres \
-d "${ASSESSMENT_DATABASE}" \
-v ON_ERROR_STOP=1 \
-f - \
< "${FULL_BACKUP}"

echo
echo "=================================================="
echo " RESTORE COMPLETE"
echo "=================================================="
echo
