#!/usr/bin/env bash

set -Eeuo pipefail

ASSESSMENT_DIR="${1:?assessment path required}"

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/mysql/assessment/assessment.env"

docker exec -i "${MYSQL_CONTAINER}" \
mysql \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
"${ASSESSMENT_DATABASE}" \
< "${ASSESSMENT_DIR}/mysql/schema.sql"

echo
echo "=================================================="
echo " MYSQL SCHEMA COMPLETE"
echo "=================================================="
echo
