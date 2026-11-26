#!/usr/bin/env bash

set -Eeuo pipefail

PHASE="${1:?phase required}"

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/mysql/assessment/assessment.env"

echo
echo "=================================================="
echo " ${PHASE}"
echo "=================================================="
echo

ORDERS="$(
docker exec "${MYSQL_CONTAINER}" \
mysql \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
-N \
"${ASSESSMENT_DATABASE}" \
-e "select order_id from customer_orders order by order_id;"
)"

COUNT=0

while read -r ORDER
do
    [ -z "${ORDER}" ] && continue
    echo "Order : ${ORDER}"
    COUNT=$((COUNT+1))
done <<< "${ORDERS}"

echo
echo "Orders : ${COUNT}"
echo
