#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# SAP ASE Kubernetes Assessment Preparation
#
# Responsibilities:
#   - Converge ASE storage/database baseline
#   - Apply customer-order assessment schema
#   - Seed baseline data
#   - Validate baseline orders
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

cd "${ROOT_DIR}"

DATABASE="${SYBASE_ASSESSMENT_DATABASE:-assessmentdb}"

PREPARE_DATABASES="$(
    realpath "${ROOT_DIR}/db-platform/sybase/deploy/kubernetes/prepare_databases.sh"
)"

EXECUTE_SQL="${SCRIPT_DIR}/execute_sql.sh"

ASSESSMENT_DIR="$(
    realpath "${ROOT_DIR}/db-platform/common/assessments/customer-order-assessment"
)"

RUNTIME_DIR="${ROOT_DIR}/db-platform/sybase/runtime/assessment"
RENDER_DIR="${RUNTIME_DIR}/rendered"

mkdir -p "${RENDER_DIR}"

fail()
{
    echo "[FAIL] $*" >&2
    exit 1
}

section()
{
    echo
    echo "=================================================="
    echo " $*"
    echo "=================================================="
    echo
}

###############################################################################
# VALIDATION
###############################################################################

[[ -x "${PREPARE_DATABASES}" ]] ||
    fail "prepare_databases.sh unavailable."

[[ -x "${EXECUTE_SQL}" ]] ||
    fail "execute_sql.sh unavailable."

for sql in schema.sql seed.sql
do
    [[ -f "${ASSESSMENT_DIR}/${sql}" ]] ||
        fail "Missing common assessment SQL: ${sql}"
done

###############################################################################
# 1. DATABASE BASELINE
###############################################################################

section "1/4 CONVERGING DATABASE BASELINE"

"${PREPARE_DATABASES}"

###############################################################################
# 2. SCHEMA
###############################################################################

section "2/4 APPLYING ASSESSMENT SCHEMA"

"${EXECUTE_SQL}" \
    "${ASSESSMENT_DIR}/schema.sql" \
    "schema.txt"

echo "[PASS] Assessment schema applied."

###############################################################################
# 3. SEED
###############################################################################

section "3/4 SEEDING ASSESSMENT DATA"

"${EXECUTE_SQL}" \
    "${ASSESSMENT_DIR}/seed.sql" \
    "seed.txt"

echo "[PASS] Assessment baseline seeded."

###############################################################################
# 4. BASELINE VALIDATION
###############################################################################

section "4/4 VALIDATING ASSESSMENT BASELINE"

BASELINE_SQL="${RENDER_DIR}/baseline_validation.sql"

cat > "${BASELINE_SQL}" <<SQL
use ${DATABASE}
go

print '=================================================='
print ' ASSESSMENT BASELINE VALIDATION'
print '=================================================='
go

declare @failures int
select @failures = 0

if not exists
(
    select 1
    from customer_orders
    where order_id = 5001
)
begin
    print 'FAIL: baseline order 5001 missing'
    select @failures = @failures + 1
end
else
    print 'PASS: baseline order 5001 exists'

if not exists
(
    select 1
    from customer_orders
    where order_id = 5002
)
begin
    print 'FAIL: baseline order 5002 missing'
    select @failures = @failures + 1
end
else
    print 'PASS: baseline order 5002 exists'

if not exists
(
    select 1
    from customer_orders
    where order_id = 5003
)
begin
    print 'FAIL: baseline order 5003 missing'
    select @failures = @failures + 1
end
else
    print 'PASS: baseline order 5003 exists'

if @failures > 0
begin
    raiserror 20000 'Assessment baseline validation failed'
end
else
begin
    print 'PASS: assessment baseline contract satisfied'
end
go

select
    order_id,
    customer_id,
    order_total,
    created_at
from customer_orders
where order_id in (5001,5002,5003)
order by order_id
go
SQL

"${EXECUTE_SQL}" \
    "${BASELINE_SQL}" \
    "baseline.txt"

echo
echo "=================================================="
echo " SYBASE ASSESSMENT BASELINE READY"
echo "=================================================="
echo
echo "Database : ${DATABASE}"
echo "Orders   : 5001, 5002, 5003"
echo
echo "[PASS] Assessment preparation complete."
echo
