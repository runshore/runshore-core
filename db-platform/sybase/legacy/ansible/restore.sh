#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
  cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/load_selected_database.sh"

BACKUP_FILE="$(
  ansible sybase_primary \
    -i "${SYBASE_INVENTORY}" \
    -m shell \
    -a "ls -1t ${BACKUP_TARGET_PATH}/${ASSESSMENT_DATABASE}/*.dmp 2>/dev/null | head -1" \
    2>/dev/null \
  | grep '^/' \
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

echo "Database : ${ASSESSMENT_DATABASE}"
echo "Backup   : ${BACKUP_FILE}"

cat > /tmp/restore_assessment.sql <<SQL
load database ${ASSESSMENT_DATABASE}
from "${BACKUP_FILE}"
go
SQL

ansible sybase_primary \
  -i "${SYBASE_INVENTORY}" \
  -m copy \
  -a "src=/tmp/restore_assessment.sql dest=/tmp/restore_assessment.sql owner=sybase group=sybase mode=0600"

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
-i /tmp/restore_assessment.sql
"
'

echo
echo "=================================================="
echo " RESTORE COMPLETE"
echo "=================================================="
