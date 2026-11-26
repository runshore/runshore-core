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

LABEL="${1:?log label required}"

BACKUP_DIR="${BACKUP_TARGET_PATH}/${ASSESSMENT_DATABASE}"

TLOG_FILE="${BACKUP_DIR}/${ASSESSMENT_DATABASE}_${LABEL}.trn"

echo
echo "=================================================="
echo " SYBASE TRANSACTION LOG BACKUP"
echo "=================================================="
echo

echo "Database : ${ASSESSMENT_DATABASE}"
echo "Label    : ${LABEL}"
echo "File     : ${TLOG_FILE}"
echo

docker exec "${SYBASE_CONTAINER}" \
bash -c "
mkdir -p '${BACKUP_DIR}'
"

cat > /tmp/tlog_backup.sql <<SQL
dump transaction ${ASSESSMENT_DATABASE}
to '${TLOG_FILE}'
go
SQL

docker cp \
/tmp/tlog_backup.sql \
"${SYBASE_CONTAINER}:/tmp/tlog_backup.sql"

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
-i /tmp/tlog_backup.sql
'
"

docker exec "${SYBASE_CONTAINER}" \
bash -c "
ls -lh '${TLOG_FILE}'
"

rm -f /tmp/tlog_backup.sql

echo
echo "=================================================="
echo " TLOG BACKUP COMPLETE"
echo "=================================================="
echo

