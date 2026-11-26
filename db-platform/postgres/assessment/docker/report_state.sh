#!/usr/bin/env bash

set -Eeuo pipefail

PHASE="${1:?phase required}"

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/postgres/assessment/assessment.env"

echo
echo "=================================================="
echo " ${PHASE}"
echo "=================================================="

ORDERS="$(
docker exec "${POSTGRES_CONTAINER}" psql -U postgres -d "${ASSESSMENT_DATABASE}" -t -A -c "SELECT order_id FROM customer_orders ORDER BY order_id;"
)"

echo

COUNT=0

while read -r ORDER_ID
do
[ -z "${ORDER_ID}" ] && continue

echo "Order : ${ORDER_ID}"

COUNT=$((COUNT + 1))

done <<< "${ORDERS}"

echo
echo "Orders : ${COUNT}"
echo
