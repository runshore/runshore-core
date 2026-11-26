#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

source "${SCRIPT_DIR}/runtime.env"

docker exec "${POSTGRES_CONTAINER}" \
psql \
-U "${POSTGRES_USER}" \
-d "${POSTGRES_DATABASE}" \
-c "
DROP EXTENSION IF EXISTS pg_stat_statements;
"

docker exec "${POSTGRES_CONTAINER}" \
psql \
-U "${POSTGRES_USER}" \
-d "${POSTGRES_DATABASE}" \
-c "
ALTER SYSTEM SET shared_preload_libraries='';
"

docker restart "${POSTGRES_CONTAINER}"

echo
echo "=================================================="
echo " POSTGRESQL ADVANCED ANALYTICS DISABLED"
echo "=================================================="
echo
