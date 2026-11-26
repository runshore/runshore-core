#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# SAP ASE Kubernetes PITR Workload
#
# PITR forward sequence:
#
#   baseline already prepared
#        |
#        +-- FULL DATABASE BACKUP
#        |
#        +-- TLOG1
#        |
#        +-- PITR marker 9999
#        |
#        +-- TLOG2       <-- recovery boundary
#        |
#        +-- post-PITR orders 10000 / 10001
#        |
#        +-- TLOG3
#
# Recovery is intentionally handled separately.
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

###############################################################################
# CONFIGURATION
###############################################################################

DATABASE="${SYBASE_ASSESSMENT_DATABASE:-assessmentdb}"

ASSESSMENT_DIR="${ROOT_DIR}/db-platform/common/assessments/customer-order-assessment"

EXECUTE_SQL="${SCRIPT_DIR}/execute_sql.sh"
BACKUP="${SCRIPT_DIR}/backup.sh"
TLOG_BACKUP="${SCRIPT_DIR}/tlog_backup.sh"

RUNTIME_DIR="${ROOT_DIR}/db-platform/sybase/runtime/assessment"
RENDER_DIR="${RUNTIME_DIR}/rendered"
EVIDENCE_DIR="${RUNTIME_DIR}/evidence"

mkdir -p \
    "${RENDER_DIR}" \
    "${EVIDENCE_DIR}"

###############################################################################
# HELPERS
###############################################################################

fail()
{
    echo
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
# PREREQUISITES
###############################################################################

[[ -x "${EXECUTE_SQL}" ]] ||
    fail "execute_sql.sh unavailable."

[[ -x "${BACKUP}" ]] ||
    fail "backup.sh unavailable."

[[ -x "${TLOG_BACKUP}" ]] ||
    fail "tlog_backup.sh unavailable."

###############################################################################
# BUILD ASE-NATIVE WORKLOAD SQL
#
# The common pitr_marker.sql and post_pitr.sql contain generic rendering
# constructs. We preserve the common assessment contract but render the
# executable ASE form here.
###############################################################################

MARKER_SQL="${RENDER_DIR}/pitr_marker.sql"
POST_PITR_SQL="${RENDER_DIR}/post_pitr.sql"
FORWARD_VALIDATION_SQL="${RENDER_DIR}/forward_pitr_validation.sql"

cat > "${MARKER_SQL}" <<SQL
use ${DATABASE}
go

print '=================================================='
print ' CREATING PITR MARKER'
print '=================================================='
go

if exists
(
    select 1
    from customer_orders
    where order_id = 9999
)
begin
    delete customer_orders
    where order_id = 9999
end
go

insert customer_orders
(
    order_id,
    customer_id,
    order_total,
    created_at
)
values
(
    9999,
    1,
    9999.99,
    getdate()
)
go

select
    order_id,
    customer_id,
    order_total,
    created_at
from customer_orders
where order_id = 9999
go
SQL

cat > "${POST_PITR_SQL}" <<SQL
use ${DATABASE}
go

print '=================================================='
print ' CREATING POST-PITR ACTIVITY'
print '=================================================='
go

if exists
(
    select 1
    from customer_orders
    where order_id = 10000
)
begin
    delete customer_orders
    where order_id = 10000
end
go

if exists
(
    select 1
    from customer_orders
    where order_id = 10001
)
begin
    delete customer_orders
    where order_id = 10001
end
go

insert customer_orders
(
    order_id,
    customer_id,
    order_total,
    created_at
)
values
(
    10000,
    1,
    10000.00,
    getdate()
)
go

insert customer_orders
(
    order_id,
    customer_id,
    order_total,
    created_at
)
values
(
    10001,
    1,
    10001.00,
    getdate()
)
go

select
    order_id,
    customer_id,
    order_total,
    created_at
from customer_orders
where order_id in (10000,10001)
order by order_id
go
SQL

cat > "${FORWARD_VALIDATION_SQL}" <<SQL
use ${DATABASE}
go

print '=================================================='
print ' FORWARD PITR WORKLOAD VALIDATION'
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

if not exists
(
    select 1
    from customer_orders
    where order_id = 9999
)
begin
    print 'FAIL: PITR marker 9999 missing'
    select @failures = @failures + 1
end
else
    print 'PASS: PITR marker 9999 exists'

if not exists
(
    select 1
    from customer_orders
    where order_id = 10000
)
begin
    print 'FAIL: post-PITR order 10000 missing'
    select @failures = @failures + 1
end
else
    print 'PASS: post-PITR order 10000 exists'

if not exists
(
    select 1
    from customer_orders
    where order_id = 10001
)
begin
    print 'FAIL: post-PITR order 10001 missing'
    select @failures = @failures + 1
end
else
    print 'PASS: post-PITR order 10001 exists'

if @failures > 0
begin
    raiserror 20000 'Forward PITR workload validation failed'
end
else
begin
    print 'PASS: forward PITR workload contract satisfied'
end
go

select
    order_id,
    customer_id,
    order_total,
    created_at
from customer_orders
where order_id in
(
    5001,
    5002,
    5003,
    9999,
    10000,
    10001
)
order by order_id
go
SQL

###############################################################################
# BANNER
###############################################################################

echo
echo "=================================================="
echo " SYBASE KUBERNETES PITR FORWARD WORKLOAD"
echo "=================================================="
echo
echo "Database         : ${DATABASE}"
echo "Recovery marker  : 9999"
echo "Recovery log     : TLOG2"
echo "Post-PITR orders : 10000, 10001"
echo

###############################################################################
# 1. FULL DATABASE BACKUP
###############################################################################

section "1/7 FULL DATABASE BACKUP"

"${BACKUP}"

echo "[PASS] Full database backup complete."

###############################################################################
# 2. TLOG1
###############################################################################

section "2/7 TRANSACTION LOG BACKUP TLOG1"

"${TLOG_BACKUP}" tlog1

echo "[PASS] TLOG1 complete."

###############################################################################
# 3. PITR MARKER
###############################################################################

section "3/7 CREATING PITR MARKER 9999"

"${EXECUTE_SQL}" \
    "${MARKER_SQL}" \
    "pitr_marker.txt"

echo "[PASS] PITR marker 9999 created."

###############################################################################
# 4. TLOG2 -- RECOVERY BOUNDARY
###############################################################################

section "4/7 TRANSACTION LOG BACKUP TLOG2"

"${TLOG_BACKUP}" tlog2

echo "[PASS] TLOG2 complete."
echo "[PASS] PITR recovery boundary captured."

###############################################################################
# 5. POST-PITR ACTIVITY
###############################################################################

section "5/7 CREATING POST-PITR ACTIVITY"

"${EXECUTE_SQL}" \
    "${POST_PITR_SQL}" \
    "post_pitr.txt"

echo "[PASS] Post-PITR orders 10000 and 10001 created."

###############################################################################
# 6. TLOG3
###############################################################################

section "6/7 TRANSACTION LOG BACKUP TLOG3"

"${TLOG_BACKUP}" tlog3

echo "[PASS] TLOG3 complete."

###############################################################################
# 7. VALIDATE FORWARD STATE
###############################################################################

section "7/7 VALIDATING FORWARD PITR STATE"

"${EXECUTE_SQL}" \
    "${FORWARD_VALIDATION_SQL}" \
    "forward_pitr.txt"

###############################################################################
# STATE
###############################################################################

cat > "${RUNTIME_DIR}/pitr_state.env" <<EOF
SYBASE_ASSESSMENT_DATABASE=${DATABASE}
SYBASE_PITR_MARKER=9999
SYBASE_PITR_RECOVERY_LOG=tlog2
SYBASE_POST_PITR_ORDER_1=10000
SYBASE_POST_PITR_ORDER_2=10001
SYBASE_PITR_FORWARD_STATE=READY
EOF

echo
echo "=================================================="
echo " SYBASE PITR FORWARD STATE READY"
echo "=================================================="
echo
echo "Baseline:"
echo "  5001"
echo "  5002"
echo "  5003"
echo
echo "PITR marker:"
echo "  9999"
echo
echo "Recovery boundary:"
echo "  TLOG2"
echo
echo "Post-PITR:"
echo "  10000"
echo "  10001"
echo
echo "[PASS] PITR forward workload complete."
echo
