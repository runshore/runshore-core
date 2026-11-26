#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/mysql/assessment/assessment.env"

docker exec "${MYSQL_CONTAINER}" \
mysql \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
"${ASSESSMENT_DATABASE}" \
-e "delete from customer_orders;"

echo
echo "=================================================="
echo " LOGICAL FAILURE INJECTED"
echo "=================================================="
echo
