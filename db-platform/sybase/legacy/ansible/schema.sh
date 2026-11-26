#!/usr/bin/env bash

set -Eeuo pipefail

ASSESSMENT_DIR="${1:?assessment path required}"

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/load_selected_database.sh"

echo
echo "=================================================="
echo " APPLY SCHEMA"
echo "=================================================="

"${ROOT_DIR}/db-platform/sybase/assessment/execute_sql.sh" \
"${ASSESSMENT_DIR}" \
schema.sql

cat > /tmp/schema_validation.sql <<SQL
use ${ASSESSMENT_DATABASE}
go

set nocount on
go

select count(*) as table_count
from sysobjects
where type = 'U'
go

select name as "Available Tables"
from sysobjects
where type = 'U'
order by name
go
SQL

ansible sybase_primary \
-i "${SYBASE_INVENTORY}" \
-m copy \
-a "src=/tmp/schema_validation.sql dest=/tmp/schema_validation.sql owner=sybase group=sybase mode=0600"

echo
echo "=================================================="
echo " SCHEMA VALIDATION"
echo "=================================================="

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
-i /tmp/schema_validation.sql
"
'

echo
echo "=================================================="
echo " SCHEMA COMPLETE"
echo "=================================================="

