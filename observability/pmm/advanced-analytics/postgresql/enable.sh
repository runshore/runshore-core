#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

source "${SCRIPT_DIR}/runtime.env"

echo
echo "=================================================="
echo " POSTGRESQL ADVANCED ANALYTICS ENABLE"
echo "=================================================="
echo

docker exec "${POSTGRES_CONTAINER}" \
psql \
-U "${POSTGRES_USER}" \
-d "${POSTGRES_DATABASE}" \
-c "
ALTER SYSTEM SET shared_preload_libraries='pg_stat_statements';
"

docker restart "${POSTGRES_CONTAINER}"

sleep 10

docker exec "${POSTGRES_CONTAINER}" \
psql \
-U "${POSTGRES_USER}" \
-d "${POSTGRES_DATABASE}" \
-c "
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
"

echo
echo "=================================================="
echo " POSTGRESQL ADVANCED ANALYTICS ENABLED"
echo "=================================================="
echo
