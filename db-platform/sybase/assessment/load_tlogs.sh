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
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"
source "${SCRIPT_DIR}/docker/load_selected_database.sh"

# ASE sa password: SYBASE_SA_PASSWORD from shared/env/sybase.env and assessment.env above
# (environment, else the image's build value). It reaches isql on stdin only.
if [[ -z "${SYBASE_SA_PASSWORD:-}" ]]
then
    echo "[FAIL] No ASE password: set it in the environment, or check SY_CFG_ASE_PASSWORD in" >&2
    echo "       db-platform/sybase/image/response-file.txt." >&2
    exit 1
fi

SYBASE_CONTAINER="sybase-assessment"

PITR_ENV="${ASSESSMENT_RUNTIME_DIR}/pitr.env"

if [ ! -f "${PITR_ENV}" ]; then
    echo "[CRITICAL] Missing ${PITR_ENV}"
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

echo
echo "=================================================="
echo " AVAILABLE TRANSACTION LOG FILES"
echo "=================================================="
echo

docker exec "${SYBASE_CONTAINER}" bash -c "
ls -lah ${BACKUP_TARGET_PATH}/${ASSESSMENT_DATABASE} 2>/dev/null || true
"

echo

TLOGS="$(
docker exec "${SYBASE_CONTAINER}" \
bash -c "
ls -1 ${BACKUP_TARGET_PATH}/${ASSESSMENT_DATABASE}/*.trn 2>/dev/null || true
" \
| sort
)"

echo
echo "=================================================="
echo " DISCOVERED TLOGS"
echo "=================================================="
echo

if [ -n "${TLOGS}" ]; then
    echo "${TLOGS}"
else
    echo "[NONE]"
fi

echo

if [ -z "${TLOGS}" ]; then
    echo "[CRITICAL] No transaction logs found."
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
echo

cat "${SQL_FILE}"

echo

docker cp \
"${SQL_FILE}" \
"${SYBASE_CONTAINER}:/tmp/load_tlogs.sql"

docker exec "${SYBASE_CONTAINER}" \
bash -c "
chown sybase:sybase /tmp/load_tlogs.sql
chmod 600 /tmp/load_tlogs.sql
"

echo
echo "=================================================="
echo " EXECUTING RECOVERY SQL"
echo "=================================================="
echo

# dbplat-ase-stdin-login: the password goes to the container on stdin, then to su on stdin.
printf '%s\n' "${SYBASE_SA_PASSWORD}" |
docker exec -i "${SYBASE_CONTAINER}" \
bash -c "
IFS= read -r ase_pw
printf '%s\n' \"\${ase_pw}\" | su - sybase -c '
IFS= read -r ase_pw
source /opt/sap/SYBASE.sh >/dev/null 2>&1

isql \
-b \
-w180 \
-Usa \
-P\"\${ase_pw}\" \
-SSYBASE \
-i /tmp/load_tlogs.sql
'
"

rm -f "${SQL_FILE}"

echo
echo "=================================================="
echo " PITR LOG RECOVERY COMPLETE"
echo "=================================================="
echo

exit 0
