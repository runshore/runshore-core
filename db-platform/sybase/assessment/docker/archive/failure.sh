#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"

docker exec "${SYBASE_CONTAINER}" bash -c "
su - sybase -c '
source /opt/dsap/SYBASE.sh >/dev/null 2>&1
isql -Usa -PSybase123 -SSYBASE -b <<SQL
use assessmentdb
go
DELETE FROM customer_orders"
go
SQL

echo
echo "=================================================="
echo " LOGICAL FAILURE INJECTED"
echo "=================================================="
echo
