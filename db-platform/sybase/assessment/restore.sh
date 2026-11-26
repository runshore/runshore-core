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

BACKUP_FILE="$(
docker exec "${SYBASE_CONTAINER}" \
bash -c "
ls -1t ${BACKUP_TARGET_PATH}/${ASSESSMENT_DATABASE}/*.dmp 2>/dev/null | head -1
" \
2>/dev/null \
| head -1 \
|| true
)"

if [ -z "${BACKUP_FILE}" ]; then

    echo
    echo "=================================================="
    echo " NO BACKUP FILES FOUND"
    echo "=================================================="
    echo
    echo "Nothing to restore."
    echo

    exit 0

fi

echo
echo "=================================================="
echo " SYBASE RESTORE"
echo "=================================================="
echo

echo "Database : ${ASSESSMENT_DATABASE}"
echo "Backup   : ${BACKUP_FILE}"
echo

cat > /tmp/restore_assessment.sql <<SQL
load database ${ASSESSMENT_DATABASE}
from '${BACKUP_FILE}'
go
SQL

docker cp \
/tmp/restore_assessment.sql \
"${SYBASE_CONTAINER}:/tmp/restore_assessment.sql"

# dbplat-ase-stdin-login: the password goes to the container on stdin, then to su on stdin.
printf '%s\n' "${SYBASE_SA_PASSWORD}" |
docker exec -i "${SYBASE_CONTAINER}" \
bash -c "
IFS= read -r ase_pw
printf '%s\n' \"\${ase_pw}\" | su - sybase -c '
IFS= read -r ase_pw
source /opt/sap/SYBASE.sh  >/dev/null 2>&1

isql \
-b \
-w180 \
-Usa \
-P\"\${ase_pw}\" \
-SSYBASE \
-i /tmp/restore_assessment.sql
'
"

rm -f /tmp/restore_assessment.sql

echo
echo "=================================================="
echo " RESTORE COMPLETE"
echo "=================================================="
echo

