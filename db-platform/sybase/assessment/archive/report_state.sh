#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

CONTAINER_NAME="sybase-assessment"

SNAPSHOT_LABEL="${1:-}"

if [ -n "${SNAPSHOT_LABEL}" ]; then
    echo "=================================================="
    echo " ${SNAPSHOT_LABEL^^}"
    echo "=================================================="
fi

ORDERS=$(
docker exec "${CONTAINER_NAME}" bash -c "
su - sybase -c '
source ~/.sybase_env >/dev/null 2>&1

isql -Usa -PSybase123 -SSYBASE -b <<SQL
use assessmentdb
go
set nocount on
go
select order_id
from customer_orders
order by order_id
go
SQL
'
" 2>/dev/null | \
grep '^[[:space:]]*[0-9][0-9]*[[:space:]]*$' || true
)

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
