#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/load_selected_database.sh"

LABEL="${1:?log label required}"

BACKUP_DIR="${BACKUP_TARGET_PATH}/${ASSESSMENT_DATABASE}"

TLOG_FILE="${BACKUP_DIR}/${ASSESSMENT_DATABASE}_${LABEL}.trn"

echo
echo "=================================================="
echo " SYBASE TRANSACTION LOG BACKUP"
echo "=================================================="

echo "Database : ${ASSESSMENT_DATABASE}"
echo "Label    : ${LABEL}"
echo "File     : ${TLOG_FILE}"

ansible sybase_primary \
-i "${SYBASE_INVENTORY}" \
-m file \
-a "path=${BACKUP_DIR} state=directory owner=sybase group=sybase mode=0755"

cat > /tmp/tlog_backup.sql <<SQL
dump transaction ${ASSESSMENT_DATABASE}
to "${TLOG_FILE}"
go
SQL

ansible sybase_primary \
-i "${SYBASE_INVENTORY}" \
-m copy \
-a "src=/tmp/tlog_backup.sql dest=/tmp/tlog_backup.sql owner=sybase group=sybase mode=0600"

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
-i /tmp/tlog_backup.sql
"
'

ansible sybase_primary \
-i "${SYBASE_INVENTORY}" \
-m shell \
-a "ls -lh ${TLOG_FILE}"

echo
echo "=================================================="
echo " TLOG BACKUP COMPLETE"
echo "=================================================="
