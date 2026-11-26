#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/load_selected_database.sh"

PITR_ENV="${ASSESSMENT_RUNTIME_DIR}/pitr.env"

if [ ! -f "${PITR_ENV}" ]; then
    echo "Missing ${PITR_ENV}"
    exit 1
fi

source "${PITR_ENV}"

echo
echo "=================================================="
echo " LOAD TRANSACTION LOGS"
echo "=================================================="
echo "Database : ${ASSESSMENT_DATABASE}"
echo "Stop Log : ${PITR_STOP_LOG}"
echo

TLOGS="$(
ansible sybase_primary \
-i "${SYBASE_INVENTORY}" \
-m shell \
-a "ls -1 ${BACKUP_TARGET_PATH}/${ASSESSMENT_DATABASE}/*.trn 2>/dev/null || true" \
| grep '\.trn$' \
| sort
)"

if [ -z "${TLOGS}" ]; then
    echo "No transaction logs found"
    exit 1
fi

SQL_FILE="$(mktemp)"

while read -r TLOG
do

    [ -z "${TLOG}" ] && continue

    cat >> "${SQL_FILE}" <<SQL
load transaction ${ASSESSMENT_DATABASE}
from "${TLOG}"
go

SQL

    BASENAME="$(basename "${TLOG}")"

    if [[ "${BASENAME}" == *"${PITR_STOP_LOG}"* ]]; then
        break
    fi

done <<< "${TLOGS}"

echo
echo "=================================================="
echo " GENERATED RECOVERY SQL"
echo "=================================================="

cat "${SQL_FILE}"

ansible sybase_primary \
-i "${SYBASE_INVENTORY}" \
-m copy \
-a "src=${SQL_FILE} dest=/tmp/load_tlogs.sql owner=sybase group=sybase mode=0600"

ansible sybase_primary \
-i "${SYBASE_INVENTORY}" \
-m shell \
-a '
su - sybase -c "
. ~/.sybase_env >/dev/null 2>&1

isql \
-b \
-w180 \
-Usa \
-P{{ sybase_sa_password }} \
-SSYBASE_ASE01 \
-i /tmp/load_tlogs.sql
"
'

rm -f "${SQL_FILE}"

echo
echo "=================================================="
echo " PITR LOG RECOVERY COMPLETE"
echo "=================================================="

