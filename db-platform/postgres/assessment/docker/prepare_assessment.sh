#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/postgres/assessment/assessment.env"

echo
echo "=================================================="
echo " PREPARE ASSESSMENT"
echo "=================================================="
echo

DB_EXISTS="$(
docker exec "${POSTGRES_CONTAINER}" \
psql \
-U postgres \
-d postgres \
-t -A \
-c "
select count(*)
from pg_database
where datname='${ASSESSMENT_DATABASE}';
"
)"

if [ "${DB_EXISTS}" = "0" ]
then

    docker exec "${POSTGRES_CONTAINER}" \
    psql \
    -U postgres \
    -d postgres \
    -c "create database ${ASSESSMENT_DATABASE};"

fi

docker exec "${POSTGRES_CONTAINER}" \
psql \
-U postgres \
-d "${ASSESSMENT_DATABASE}" \
-c "select current_database();"

echo
echo "=================================================="
echo " ASSESSMENT DATABASE READY"
echo "=================================================="
echo
