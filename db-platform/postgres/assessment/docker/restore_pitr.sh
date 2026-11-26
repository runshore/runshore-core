#!/usr/bin/env bash

set -Eeuo pipefail


ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/postgres/assessment/assessment.env"

echo
echo "=================================================="
echo " REPLAY PITR MARKER"
echo "=================================================="
echo

docker exec -i "${POSTGRES_CONTAINER}" \
psql \
-U postgres \
-d "${ASSESSMENT_DATABASE}" \
-v ON_ERROR_STOP=1 \
-f - \
< "${ASSESSMENT_DIR}/postgres/pitr_marker.sql"

echo
echo "=================================================="
echo " PITR REPLAY COMPLETE"
echo "=================================================="
echo
