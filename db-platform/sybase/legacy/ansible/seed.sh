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
echo " APPLY SEED DATA"
echo "=================================================="

"${ROOT_DIR}/db-platform/sybase/assessment/execute_sql.sh" \
"${ASSESSMENT_DIR}" \
seed.sql

cat > /tmp/seed_validation.sql <<SQL
use ${ASSESSMENT_DATABASE}
go

select count(*) as customers
from customers
go

select count(*) as products
from products
go

select count(*) as customer_orders
from customer_orders
go
SQL

ansible sybase_primary \
-i "${SYBASE_INVENTORY}" \
-m copy \
-a "src=/tmp/seed_validation.sql dest=/tmp/seed_validation.sql owner=sybase group=sybase mode=0600"

echo
echo "=================================================="
echo " SEED VALIDATION"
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
-i /tmp/seed_validation.sql
"
'

echo
echo "=================================================="
echo " SEED COMPLETE"
echo "=================================================="

