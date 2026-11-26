#!/usr/bin/env bash

set -Eeuo pipefail

ASSESSMENT_DIR="${1:?assessment path required}"

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/postgres/assessment/assessment.env"

docker exec -i "${POSTGRES_CONTAINER}" psql -U postgres -d "${ASSESSMENT_DATABASE}" -v ON_ERROR_STOP=1 -f - < "${ASSESSMENT_DIR}/postgres/schema.sql"

echo
echo "=================================================="
echo " POSTGRES SCHEMA COMPLETE"
echo "=================================================="
echo
