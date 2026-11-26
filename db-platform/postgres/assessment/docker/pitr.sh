#!/usr/bin/env bash

set -Eeuo pipefail

ACTION="${1:?action required}"

ASSESSMENT_DIR="${2:-}"

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/postgres/assessment/assessment.env"

WAL_DIR="${ROOT_DIR}/runtime/assessments/postgres/wal"

mkdir -p "${WAL_DIR}"

case "${ACTION}" in

marker)

docker exec -i "${POSTGRES_CONTAINER}" \
psql \
-U postgres \
-d "${ASSESSMENT_DATABASE}" \
-v ON_ERROR_STOP=1 \
-f - \
< "${ASSESSMENT_DIR}/postgres/pitr_marker.sql"

echo
echo "=================================================="
echo " PITR MARKER INSERTED"
echo "=================================================="
echo

echo
echo "=================================================="
echo " VERIFY PITR MARKER"
echo "=================================================="

docker exec "${POSTGRES_CONTAINER}" \
psql \
-U postgres \
-d "${ASSESSMENT_DATABASE}" \
-t -A \
-c "
select order_id
from customer_orders
where order_id=9999;
"

echo
echo "Marker verified"
echo
;;

post_pitr)

docker exec -i "${POSTGRES_CONTAINER}" \
psql \
-U postgres \
-d "${ASSESSMENT_DATABASE}" \
-v ON_ERROR_STOP=1 \
-f - \
< "${ASSESSMENT_DIR}/postgres/post_pitr.sql"

echo
echo "=================================================="
echo " POST PITR ACTIVITY COMPLETE"
echo "=================================================="
echo
;;

txn_backup)

TS="$(date +%Y%m%d_%H%M%S)"

RECOVERY_POSITION="$(
docker exec "${POSTGRES_CONTAINER}" \
psql \
-U postgres \
-d "${ASSESSMENT_DATABASE}" \
-t -A \
-c "${RECOVERY_POSITION_COMMAND}"
)"

CAPTURE_FILE="${WAL_DIR}/wal-${TS}.lsn"

echo "${RECOVERY_POSITION}" > "${CAPTURE_FILE}"

if [ ! -s "${CAPTURE_FILE}" ]
then
    echo "ERROR: ${RECOVERY_POSITION_LABEL} capture failed"
    exit 1
fi

echo
echo "=================================================="
echo " ${RECOVERY_POSITION_LABEL} CAPTURE COMPLETE"
echo "=================================================="
echo "Capture  : ${TS}"
echo "Position : ${RECOVERY_POSITION}"
echo "File     : ${CAPTURE_FILE}"
echo
;;

*)

echo "Unsupported action: ${ACTION}"
exit 1
;;

esac
