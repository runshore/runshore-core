#!/usr/bin/env bash

set -Eeuo pipefail

ASSESSMENT_DIR="${1:?assessment path required}"

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/mysql/assessment/assessment.env"

echo
echo "=================================================="
echo " REPLAY PITR MARKER"
echo "=================================================="
echo

docker exec -i "${MYSQL_CONTAINER}" \
mysql \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
"${ASSESSMENT_DATABASE}" \
< "${ASSESSMENT_DIR}/mysql/pitr_marker.sql"

echo
echo "=================================================="
echo " PITR REPLAY COMPLETE"
echo "=================================================="
echo

echo
echo "=================================================="
echo " VERIFY PITR MARKER"
echo "=================================================="
echo

docker exec "${MYSQL_CONTAINER}" \
mysql \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
"${ASSESSMENT_DATABASE}" \
-N -e "
select order_id
from customer_orders
where order_id=9999;
"

echo
