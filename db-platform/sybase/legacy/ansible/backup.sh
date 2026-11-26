#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/load_selected_database.sh"

BACKUP_ID="$(date +%Y%m%d_%H%M%S)"

BACKUP_DIR="${BACKUP_TARGET_PATH}/${ASSESSMENT_DATABASE}"
BACKUP_FILE="${BACKUP_DIR}/${ASSESSMENT_DATABASE}_${BACKUP_ID}.dmp"

echo
echo "=================================================="
echo " DATABASE BACKUP"
echo "=================================================="
echo "Assessment : ${ASSESSMENT_NAME}"
echo "Database   : ${ASSESSMENT_DATABASE}"
echo "Backup Dir : ${BACKUP_DIR}"
echo

ansible sybase_primary \
-i "${SYBASE_INVENTORY}" \
-m file \
-a "path=${BACKUP_DIR} state=directory owner=sybase group=sybase mode=0755"

cat <<SQL >/tmp/sybase_assessment_backup.sql
dump database ${ASSESSMENT_DATABASE}
to "${BACKUP_FILE}"
go
SQL

ansible sybase_primary \
-i "${SYBASE_INVENTORY}" \
-m copy \
-a "src=/tmp/sybase_assessment_backup.sql dest=/tmp/sybase_assessment_backup.sql owner=sybase group=sybase mode=0600"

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
-i /tmp/sybase_assessment_backup.sql
"
'

ansible sybase_primary \
-i "${SYBASE_INVENTORY}" \
-m shell \
-a "
ls -lh ${BACKUP_FILE}
"

echo
echo "=================================================="
echo " BACKUP COMPLETE"
echo "=================================================="
echo "Database    : ${ASSESSMENT_DATABASE}"
echo "Backup File : ${BACKUP_FILE}"
echo

rm -f /tmp/sybase_assessment_backup.sql
