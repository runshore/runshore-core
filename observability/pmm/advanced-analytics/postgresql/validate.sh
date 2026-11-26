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
-c "show shared_preload_libraries;"

docker exec "${POSTGRES_CONTAINER}" \
psql \
-U "${POSTGRES_USER}" \
-d "${POSTGRES_DATABASE}" \
-c "
select count(*)
from pg_stat_statements;
"

echo
echo "=================================================="
echo " POSTGRESQL ADVANCED ANALYTICS VALIDATED"
echo "=================================================="
echo
