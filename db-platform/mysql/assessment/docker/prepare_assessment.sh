#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/mysql/assessment/assessment.env"

echo
echo "=================================================="
echo " PREPARE ASSESSMENT"
echo "=================================================="
echo

docker exec "${MYSQL_CONTAINER}" \
mysql \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
-e "
drop database if exists ${ASSESSMENT_DATABASE};
create database ${ASSESSMENT_DATABASE};
"

docker exec "${MYSQL_CONTAINER}" \
mysql \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
-e "
select schema_name
from information_schema.schemata
where schema_name='${ASSESSMENT_DATABASE}';
"

echo
echo "=================================================="
echo " ASSESSMENT DATABASE READY"
echo "=================================================="
echo
