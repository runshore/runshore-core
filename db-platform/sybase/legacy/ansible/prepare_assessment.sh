#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/docker/load_selected_database.sh"

echo
echo "=================================================="
echo " PREPARE ASSESSMENT"
echo "=================================================="

cat <<SQL >/tmp/prepare_assessment.sql
use master
go

if not exists
(
    select 1
    from sysdatabases
    where name = '${ASSESSMENT_DATABASE}'
)
begin

    create database ${ASSESSMENT_DATABASE}
    on datadev='500M'
    log on logdev='200M'

end
go

sp_helpdb ${ASSESSMENT_DATABASE}
go
SQL

ansible sybase_primary \
-i "${SYBASE_INVENTORY}" \
-m copy \
-a "src=/tmp/prepare_assessment.sql dest=/tmp/prepare_assessment.sql owner=sybase group=sybase mode=0600"

ansible sybase_primary \
-i "${SYBASE_INVENTORY}" \
-m shell \
-a '
su - sybase -c "
source /opt/sap/SYBASE.sh  >/dev/null 2>&1

isql \
-b \
-w180 \
-Usa \
-P{{ sybase_sa_password }} \
-SSYBASE \
-i /tmp/prepare_assessment.sql
"
'

echo
echo "=================================================="
echo " ASSESSMENT DATABASE READY"
echo "=================================================="
