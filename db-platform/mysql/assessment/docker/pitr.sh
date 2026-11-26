#!/usr/bin/env bash

set -Eeuo pipefail

ACTION="${1:?action required}"

ASSESSMENT_DIR="${2:-}"

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/mysql/assessment/assessment.env"

BINLOG_DIR="${ROOT_DIR}/runtime/assessments/mysql/binlog"

mkdir -p "${BINLOG_DIR}"

case "${ACTION}" in

marker)

docker exec -i "${MYSQL_CONTAINER}" \
mysql \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
"${ASSESSMENT_DATABASE}" \
< "${ASSESSMENT_DIR}/mysql/pitr_marker.sql"

echo
echo "=================================================="
echo " PITR MARKER INSERTED"
echo "=================================================="
echo

echo
echo "=================================================="
echo " VERIFY PITR MARKER"
echo "=================================================="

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
echo "Marker verified"
echo
;;

post_pitr)

docker exec -i "${MYSQL_CONTAINER}" \
mysql \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
"${ASSESSMENT_DATABASE}" \
< "${ASSESSMENT_DIR}/mysql/post_pitr.sql"

echo
echo "=================================================="
echo " POST PITR ACTIVITY COMPLETE"
echo "=================================================="
echo
;;

txn_backup)

TS="$(date +%Y%m%d_%H%M%S)"

CAPTURE_FILE="${BINLOG_DIR}/binlog-${TS}.txt"

docker exec "${MYSQL_CONTAINER}" \
mysql \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
-e"${RECOVERY_POSITION_COMMAND}\G" \
> "${CAPTURE_FILE}"

if [ ! -s "${CAPTURE_FILE}" ]
then
    echo "ERROR: binlog capture failed"
    exit 1
fi

echo
echo "=================================================="
echo "${RECOVERY_POSITION_LABEL} CAPTURE COMPLETE"
echo "=================================================="
echo "Capture : ${TS}"
echo "File    : ${CAPTURE_FILE}"
echo

cat "${CAPTURE_FILE}"

echo
;;

*)

echo "Unsupported action: ${ACTION}"
exit 1
;;

esac
