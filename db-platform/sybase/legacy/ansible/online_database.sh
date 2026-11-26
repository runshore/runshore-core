#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/load_selected_database.sh"

echo
echo "=================================================="
echo " RECOVERY COMPLETION"
echo "=================================================="
echo "Database : ${ASSESSMENT_DATABASE}"
echo

cat >/tmp/online_database.sql <<SQL
online database ${ASSESSMENT_DATABASE}
go
SQL

ansible sybase_primary \
-i "${SYBASE_INVENTORY}" \
-m copy \
-a "src=/tmp/online_database.sql dest=/tmp/online_database.sql owner=sybase group=sybase mode=0600"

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
-i /tmp/online_database.sql
"
'

rm -f /tmp/online_database.sql

echo
echo "=================================================="
echo " DATABASE ONLINE"
echo "=================================================="

