#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"
source "${SCRIPT_DIR}/load_selected_database.sh"

METADATA="${ROOT_DIR}/db-platform/sybase/metadata.yaml"

CONTAINER_NAME="$(
awk '/name:/ && p==1 {print $2;exit} /container:/ {p=1}' "${METADATA}"
)"

SQL_PROFILE="$(
awk '/profile:/ {print $2;exit}' "${METADATA}"
)"

ISQL="$(
awk '/client:/ {print $2;exit}' "${METADATA}"
)"

SERVER="$(
awk '/server:/ {print $2;exit}' "${METADATA}"
)"

USERNAME="$(
awk '/username:/ {print $2;exit}' "${METADATA}"
)"

PASSWORD="$(
awk '/password:/ {print $2;exit}' "${METADATA}"
)"

###############################################################################
# PREREQUISITES
###############################################################################

docker ps --format '{{.Names}}' |
grep -qx "${CONTAINER_NAME}" || {
    echo "[FAIL] Sybase container not running: ${CONTAINER_NAME}"
    exit 1
}

###############################################################################
# ORDER STATE
###############################################################################

order_exists()
{
    local order_id="$1"
    local result

    result="$(
        docker exec "${CONTAINER_NAME}" bash -c "
cat > /tmp/assessment_order_state.sql <<'SQL'
set nocount on
go

use ${ASSESSMENT_DATABASE}
go

select count(*)
from customer_orders
where order_id = ${order_id}
go
SQL

chown sybase:sybase /tmp/assessment_order_state.sql
chmod 644 /tmp/assessment_order_state.sql

su - sybase -c '
source ${SQL_PROFILE} >/dev/null 2>&1

${ISQL} \
-b \
-w180 \
-U${USERNAME} \
-P${PASSWORD} \
-S${SERVER} \
-i /tmp/assessment_order_state.sql
'
"
    )"

    result="$(
        printf '%s\n' "${result}" |
        tr -d '\r' |
        awk '
        /^[[:space:]]*[0-9]+[[:space:]]*$/ {
            gsub(/[[:space:]]/, "", $0)
            value=$0
        }
        END {
            if (value == "") {
                print "0"
            } else {
                print value
            }
        }
        '
    )"

    if [ "${result}" -gt 0 ]; then
        printf '%s\n' "Present"
    else
        printf '%s\n' "Absent"
    fi
}

###############################################################################
# SCOREBOARD
###############################################################################

echo
echo "=================================================="
echo " CUSTOMER ORDER PITR SCOREBOARD"
echo "=================================================="
echo

echo "Platform   : Sybase ASE"
echo "Assessment : ${ASSESSMENT_NAME}"
echo

printf "%-8s %-10s %-11s %s\n" \
"Order" \
"Expected" \
"Actual" \
"Status"

printf "%-8s %-10s %-11s %s\n" \
"-----" \
"--------" \
"----------" \
"------"

FAILED=0

validate_order()
{
    local order_id="$1"
    local expected="$2"
    local actual
    local status

    actual="$(order_exists "${order_id}")"

    if [ "${actual}" = "${expected}" ]; then
        status="PASS"
    else
        status="FAIL"
        FAILED=$((FAILED + 1))
    fi

    printf "%-8s %-10s %-11s %s\n" \
    "${order_id}" \
    "${expected}" \
    "${actual}" \
    "${status}"
}

validate_order 5001 Present
validate_order 5002 Present
validate_order 5003 Present
validate_order 9999 Present
validate_order 10000 Absent

echo

###############################################################################
# RESULT
###############################################################################

if [ "${FAILED}" -eq 0 ]; then
    echo "=================================================="
    echo " ASSESSMENT RESULT : PASS"
    echo "=================================================="
    echo

    exit 0
fi

echo "=================================================="
echo " ASSESSMENT RESULT : FAIL"
echo "=================================================="
echo

exit 1
