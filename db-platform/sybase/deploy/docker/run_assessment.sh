#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Sybase ASE Docker PITR Assessment
#
# Contract:
#
#   baseline:       5001, 5002, 5003
#   full dump
#   tlog1
#   marker:         9999
#   tlog2           <-- PITR recovery boundary
#   post-PITR:      10000
#   tlog3           <-- deliberately excluded from recovery
#   logical failure
#   load full
#   load tlog1
#   load tlog2
#   online database
#   validation
#
# PASS:
#
#   5001  Present
#   5002  Present
#   5003  Present
#   9999  Present
#   10000 Absent
###############################################################################

###############################################################################
# PATHS
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SYBASE_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

ASSESSMENT_ENV="${SYBASE_ROOT}/assessment/assessment.env"

if [[ -f "${ASSESSMENT_ENV}" ]]; then
    # shellcheck disable=SC1090
    source "${ASSESSMENT_ENV}"
fi

###############################################################################
# CONFIGURATION
###############################################################################

CONTAINER="${SYBASE_CONTAINER:-sybase-assessment}"
SERVER="${SYBASE_SERVER:-SYBASE}"
# ASE sa login: from the environment (SYBASE_SA_PASSWORD, e.g. assessment.env) when set, otherwise the password the image was
# built with (db-platform/sybase/common/ase_image_password.sh). No password is written here.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../common" && pwd)/ase_image_password.sh"
PASSWORD="${SYBASE_SA_PASSWORD:-$(dbplat_ase_image_password || true)}"
if [[ -z "${PASSWORD}" ]]
then
    echo "[FAIL] No ASE password: set it in the environment, or check SY_CFG_ASE_PASSWORD in" >&2
    echo "       db-platform/sybase/image/response-file.txt." >&2
    exit 1
fi

DATABASE="${ASSESSMENT_DATABASE:-assessmentdb}"
ASSESSMENT="${ASSESSMENT_NAME:-customer-order-assessment}"

# Assessment preflight:
#   1. validate the deployed database environment
#   2. if validation fails, run the full Docker deployment
#   3. validate again
#   4. only then continue the assessment
DEPLOY_SCRIPT="${SYBASE_ROOT}/deploy/docker/deploy.sh"
VALIDATION_SCRIPT="${SCRIPT_DIR}/validation.sh"

RUN_ID="assessment_$(date -u +%Y%m%d_%H%M%S)"
TIMESTAMP="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

RUNTIME_DIR="${SYBASE_ROOT}/runtime"
LOG_DIR="${RUNTIME_DIR}/logs"
EVIDENCE_DIR="${RUNTIME_DIR}/evidence/docker"

LOG_FILE="${LOG_DIR}/assessment_docker_${RUN_ID}.log"
RESULT_FILE="${EVIDENCE_DIR}/${RUN_ID}_result.txt"

BACKUP_DIR="/sybase/dumps/${DATABASE}/${RUN_ID}"

FULL_DUMP="${BACKUP_DIR}/${DATABASE}.dmp"
TLOG1_DUMP="${BACKUP_DIR}/${DATABASE}_tlog1.trn"
TLOG2_DUMP="${BACKUP_DIR}/${DATABASE}_tlog2.trn"
TLOG3_DUMP="${BACKUP_DIR}/${DATABASE}_tlog3.trn"

mkdir -p "${LOG_DIR}" "${EVIDENCE_DIR}"

###############################################################################
# STATE
###############################################################################

PREPARE_STATUS="NOT_RUN"
WORKLOAD_STATUS="NOT_RUN"
RECOVERY_STATUS="NOT_RUN"

BASELINE_STATUS="not-validated"
MARKER_STATUS="not-validated"
POST_PITR_STATUS="not-validated"

RESULT_WRITTEN="false"

###############################################################################
# LOGGING
###############################################################################

exec > >(tee -a "${LOG_FILE}") 2>&1

# Captured so on_exit can explicitly wait for this process substitution's
# tee subprocess to finish flushing before the script actually
# terminates -- see the note on TEE_PID in on_exit() below for why this
# matters.
TEE_PID=$!

###############################################################################
# DISPLAY
###############################################################################

banner() {
    echo
    echo "=================================================="
    echo " $*"
    echo "=================================================="
    echo
}

###############################################################################
# RESULT ARTIFACT
###############################################################################

write_result() {
    local result="$1"

    cat > "${RESULT_FILE}" <<RESULT
==================================================
 SYBASE ASE DOCKER PITR ASSESSMENT
==================================================

Timestamp   : ${TIMESTAMP}
Result      : ${result}
Role        : migration-source
Assessment  : ${ASSESSMENT}
Runtime     : docker
Database    : ${DATABASE}
Container   : ${CONTAINER}
Run ID      : ${RUN_ID}

Execution:
  prepare_assessment.sh : ${PREPARE_STATUS}
  pitr_workload.sh      : ${WORKLOAD_STATUS}
  pitr_recovery.sh      : ${RECOVERY_STATUS}

Recovery contract:
  baseline orders       : ${BASELINE_STATUS}
  PITR marker 9999      : ${MARKER_STATUS}
  post-PITR activity    : ${POST_PITR_STATUS}

Log:
  ${LOG_FILE}
RESULT

    RESULT_WRITTEN="true"
}

fail() {
    echo
    echo "[FAIL] $*"
    echo

    write_result "FAIL"

    exit 1
}

on_exit() {
    local rc=$?

    if [[ "${rc}" -ne 0 ]] &&
       [[ "${RESULT_WRITTEN}" != "true" ]]; then
        write_result "FAIL"
    fi

    # exec > >(tee -a "${LOG_FILE}") above redirects all output through
    # a background tee process. Confirmed live: the scoreboard table
    # (the last thing printed before a normal exit 0) went missing from
    # the terminal even though the assessment itself completed
    # correctly -- a known bash gotcha with this exact pattern: the
    # parent script exiting doesn't automatically wait for that
    # background tee to finish flushing whatever it was last given, so
    # output written right before exit can be lost on the terminal (it
    # more often survives in the log file itself, since regular file
    # writes tend to flush more reliably than what's visible on-screen).
    # Explicitly closing this script's own stdout/stderr and waiting for
    # tee here, on every exit path via this trap, gives it a chance to
    # actually finish writing everything out first.
    exec 1>&- 2>&-
    wait "${TEE_PID}" 2>/dev/null || true
}

trap on_exit EXIT

###############################################################################
# CONTAINER VALIDATION
###############################################################################

require_container() {
    if ! docker inspect "${CONTAINER}" >/dev/null 2>&1; then
        fail "Container does not exist: ${CONTAINER}"
    fi

    local running

    running="$(
        docker inspect \
            --format '{{.State.Running}}' \
            "${CONTAINER}" \
            2>/dev/null || true
    )"

    if [[ "${running}" != "true" ]]; then
        fail "Container is not running: ${CONTAINER}"
    fi
}


###############################################################################
# ASE SQL EXECUTION
#
# ASE Open Client in this image does not support C.UTF-8.
#
# Every isql execution therefore runs:
#
#   su - sybase
#   LANG=C
#   LC_ALL=C
#   source /opt/sap/SYBASE.sh
#
# SQL supplied to this function MUST contain its own "go" terminators.
###############################################################################

isql_exec() {
    local sql="$1"
    local sql_file="/tmp/${RUN_ID}_${RANDOM}_$$.sql"
    local output_file="/tmp/${RUN_ID}_${RANDOM}_$$_output.txt"

    docker exec -i "${CONTAINER}" \
        bash -c "cat > '${sql_file}'" <<< "${sql}" ||
        return 1

    docker exec "${CONTAINER}" bash -c "
        chown sybase:sybase '${sql_file}'
        chmod 600 '${sql_file}'
    " || return 1

    local rc=0

    # dbplat-ase-stdin-login: the password goes to the container on stdin, then to su on stdin.
    printf '%s\n' "${PASSWORD}" |
    docker exec -i "${CONTAINER}" bash -c "
        IFS= read -r ase_pw
        printf '%s\n' \"\${ase_pw}\" | su - sybase -c '
            IFS= read -r ase_pw
            export LANG=C
            export LC_ALL=C

            source /opt/sap/SYBASE.sh >/dev/null 2>&1

            export LANG=C
            export LC_ALL=C

            isql \
                -b \
                -w180 \
                -Usa \
                -P\"\${ase_pw}\" \
                -S\"${SERVER}\" \
                -i \"${sql_file}\"
        '
    " > "${output_file}" 2>&1 || rc=$?

    cat "${output_file}"

    #
    # ASE/isql can emit SQL errors without returning a useful shell
    # failure status. Detect ASE error messages explicitly.
    #

    if grep -Eq \
        '^Msg [0-9]+, Level|CT-LIBRARY error|CS-LIBRARY error|context allocation routine failed|An error occurred' \
        "${output_file}"; then

        rc=1
    fi

    rm -f "${output_file}"

    docker exec "${CONTAINER}" \
        rm -f "${sql_file}" >/dev/null 2>&1 || true

    return "${rc}"
}

###############################################################################
# INTEGER QUERY
###############################################################################

query_integer() {
    local sql="$1"
    local output
    local value

    if ! output="$(isql_exec "${sql}")"; then
        printf '%s\n' "${output}" >&2
        return 1
    fi

    value="$(
        printf '%s\n' "${output}" |
        tr -d '\r' |
        awk '
            /^[[:space:]]*[0-9]+[[:space:]]*$/ {
                gsub(/[[:space:]]/, "", $0)
                value=$0
            }
            END {
                if (value != "")
                    print value
            }
        '
    )"

    if [[ ! "${value}" =~ ^[0-9]+$ ]]; then
        echo "[ERROR] Expected integer SQL result." >&2
        printf '%s\n' "${output}" >&2
        return 1
    fi

    printf '%s\n' "${value}"
}

###############################################################################
# ASE READINESS
###############################################################################

wait_for_ase() {
    local attempt

    for attempt in $(seq 1 30); do

        if isql_exec "
select @@servername
go
" >/dev/null 2>&1; then
            return 0
        fi

        echo "[WAIT] ASE not ready (${attempt}/30)..."

        sleep 2
    done

    return 1
}

###############################################################################
# PREFLIGHT
###############################################################################

banner "SYBASE ASE DOCKER PITR ASSESSMENT"

echo "Assessment : ${ASSESSMENT}"
echo "Database   : ${DATABASE}"
echo "Container  : ${CONTAINER}"
echo "Server     : ${SERVER}"
echo "Run ID     : ${RUN_ID}"
echo "Evidence   : ${RESULT_FILE}"
echo

require_container

echo "[INFO] Checking deployed assessment environment..."

if ! "${VALIDATION_SCRIPT}"; then
    echo "[INFO] Assessment environment is not valid."
    echo "[INFO] Running full Docker deployment..."

    [[ -x "${DEPLOY_SCRIPT}" ]] ||
        fail "Docker deployment script is missing or not executable: ${DEPLOY_SCRIPT}"

    "${DEPLOY_SCRIPT}" ||
        fail "Full Docker deployment failed."

    echo "[INFO] Re-validating assessment environment..."

    "${VALIDATION_SCRIPT}" ||
        fail "Assessment environment validation failed after deployment."
fi

echo "[PASS] Assessment environment validated."

require_container

echo "[INFO] Checking ASE connectivity..."

if ! wait_for_ase; then
    fail "ASE is not accepting SQL connections."
fi

echo "[PASS] ASE connection established."

###############################################################################
# BACKUP DIRECTORY


echo "[INFO] Preparing backup directory..."

docker exec "${CONTAINER}" bash -c "
    mkdir -p '${BACKUP_DIR}'
    chown -R sybase:sybase '${BACKUP_DIR}'
    chmod 775 '${BACKUP_DIR}'
" || fail "Unable to prepare ${BACKUP_DIR}."

###############################################################################
# PREPARE ASSESSMENT DATABASE
###############################################################################

banner "PREPARE ASSESSMENT"

echo "[INFO] Checking database state..."

DATABASE_EXISTS="$(
    query_integer "
set nocount on
go

use master
go

select count(*)
from sysdatabases
where name='${DATABASE}'
go
"
)" || fail "Unable to inspect database state."

if [[ "${DATABASE_EXISTS}" != "0" ]]; then

    echo "[INFO] Removing previous ${DATABASE}..."

    isql_exec "
use master
go

drop database ${DATABASE}
go
" || fail "Unable to drop previous ${DATABASE}."

fi

echo "[INFO] Ensuring ASE storage devices exist..."

# CREATE DATABASE below assumed data_dev/log_dev already existed as
# Sybase devices. Confirmed live this doesn't always hold -- fails with
# "There is no disk named 'data_dev'" on a container that hasn't had
# these initialized. This is the actual live execution path (run_assessment.sh
# has its own inline CREATE DATABASE, never calls the separate
# prepare_assessment.sh in this same directory -- confirmed by grepping
# this file for any invocation of it and finding none). device_init.sql
# is idempotent (only creates a device "if not exists" against
# master..sysdevices), safe to run on every assessment.
docker exec "${CONTAINER}" bash -c '
mkdir -p /sybase/data /sybase/log /sybase/temp /sybase/backups
chmod 777 /sybase/data /sybase/log /sybase/temp /sybase/backups
' || fail "Unable to prepare ASE storage directories."

isql_exec "$(cat "${SYBASE_ROOT}/deploy/docker/device_init.sql")" ||
    fail "Unable to initialize ASE storage devices."

echo "[PASS] ASE storage devices ready."

echo "[INFO] Creating ${DATABASE} on data_dev/log_dev..."

isql_exec "
use master
go

create database ${DATABASE}
on data_dev='500M'
log on log_dev='200M'
go

sp_helpdb ${DATABASE}
go
" || fail "Unable to create ${DATABASE}."

echo "[PASS] Assessment database created."

###############################################################################
# SCHEMA
###############################################################################

echo "[INFO] Creating customer_orders schema..."

isql_exec "
use ${DATABASE}
go

create table customer_orders
(
    order_id       int          not null,
    customer_name  varchar(100) not null,
    order_status   varchar(30)  not null,
    created_at     datetime     not null,

    constraint pk_customer_orders
        primary key (order_id)
)
go
" || fail "Unable to create customer_orders."

###############################################################################
# BASELINE
###############################################################################

echo "[INFO] Loading baseline orders..."

isql_exec "
use ${DATABASE}
go

insert customer_orders
values (5001, 'Customer 5001', 'BASELINE', getdate())
go

insert customer_orders
values (5002, 'Customer 5002', 'BASELINE', getdate())
go

insert customer_orders
values (5003, 'Customer 5003', 'BASELINE', getdate())
go
" || fail "Unable to insert baseline orders."

BASELINE_COUNT="$(
    query_integer "
set nocount on
go

use ${DATABASE}
go

select count(*)
from customer_orders
where order_id in (5001,5002,5003)
go
"
)" || fail "Unable to validate baseline orders."

if [[ "${BASELINE_COUNT}" != "3" ]]; then
    fail "Expected 3 baseline orders; found ${BASELINE_COUNT}."
fi

PREPARE_STATUS="PASS"

echo "[PASS] Baseline orders validated."

###############################################################################
# FULL BACKUP
###############################################################################

banner "PITR WORKLOAD"

echo "[INFO] Creating FULL backup..."

isql_exec "
dump database ${DATABASE}
to '${FULL_DUMP}'
go
" || fail "FULL database backup failed."

docker exec "${CONTAINER}" \
    test -s "${FULL_DUMP}" ||
    fail "FULL backup file was not created."

echo "[PASS] FULL backup created."

###############################################################################
# TLOG1
###############################################################################

echo "[INFO] Creating TLOG1..."

isql_exec "
dump transaction ${DATABASE}
to '${TLOG1_DUMP}'
go
" || fail "TLOG1 backup failed."

docker exec "${CONTAINER}" \
    test -s "${TLOG1_DUMP}" ||
    fail "TLOG1 file was not created."

echo "[PASS] TLOG1 created."

###############################################################################
# PITR MARKER
###############################################################################

echo "[INFO] Creating PITR marker 9999..."

isql_exec "
use ${DATABASE}
go

insert customer_orders
values (9999, 'PITR Marker', 'PITR_MARKER', getdate())
go
" || fail "Unable to create PITR marker."

MARKER_COUNT="$(
    query_integer "
set nocount on
go

use ${DATABASE}
go

select count(*)
from customer_orders
where order_id=9999
go
"
)" || fail "Unable to validate PITR marker."

if [[ "${MARKER_COUNT}" != "1" ]]; then
    fail "PITR marker 9999 was not created."
fi

echo "[PASS] PITR marker created."

###############################################################################
# TLOG2 - RECOVERY BOUNDARY
###############################################################################

echo "[INFO] Creating TLOG2 recovery boundary..."

isql_exec "
dump transaction ${DATABASE}
to '${TLOG2_DUMP}'
go
" || fail "TLOG2 backup failed."

docker exec "${CONTAINER}" \
    test -s "${TLOG2_DUMP}" ||
    fail "TLOG2 file was not created."

echo "[PASS] PITR recovery boundary captured."

###############################################################################
# POST-PITR ACTIVITY
###############################################################################

echo "[INFO] Creating post-PITR activity..."

isql_exec "
use ${DATABASE}
go

insert customer_orders
values (10000, 'Post PITR 10000', 'POST_PITR', getdate())
go
" || fail "Unable to create post-PITR activity."

POST_COUNT="$(
    query_integer "
set nocount on
go

use ${DATABASE}
go

select count(*)
from customer_orders
where order_id=10000
go
"
)" || fail "Unable to validate post-PITR activity."

if [[ "${POST_COUNT}" != "1" ]]; then
    fail "Post-PITR order 10000 was not created."
fi

###############################################################################
# TLOG3
###############################################################################

echo "[INFO] Creating TLOG3..."

isql_exec "
dump transaction ${DATABASE}
to '${TLOG3_DUMP}'
go
" || fail "TLOG3 backup failed."

docker exec "${CONTAINER}" \
    test -s "${TLOG3_DUMP}" ||
    fail "TLOG3 file was not created."

echo "[PASS] TLOG3 created."
echo "[INFO] TLOG3 will deliberately NOT be loaded during recovery."

WORKLOAD_STATUS="PASS"

###############################################################################
# LOGICAL FAILURE
#
# This mirrors the proven old assessment model:
# apply a logical failure rather than dropping the database.
#
# We delete the assessment rows. The database itself remains available for
# the subsequent load database operation.
###############################################################################

banner "APPLY LOGICAL FAILURE"

echo "[INFO] Destroying customer-order state..."

isql_exec "
use ${DATABASE}
go

delete from customer_orders
go
" || fail "Unable to apply logical failure."

FAILURE_COUNT="$(
    query_integer "
set nocount on
go

use ${DATABASE}
go

select count(*)
from customer_orders
go
"
)" || fail "Unable to validate logical failure."

if [[ "${FAILURE_COUNT}" != "0" ]]; then
    fail "Logical failure did not remove assessment rows."
fi

echo "[PASS] Logical failure confirmed."


###############################################################################
# RESTORE FULL
###############################################################################

banner "PITR RECOVERY"

echo "[INFO] Loading FULL backup..."

isql_exec "
load database ${DATABASE}
from '${FULL_DUMP}'
go
" || fail "FULL database restore failed."

echo "[PASS] FULL backup loaded."

###############################################################################
# LOAD TLOG1
###############################################################################

echo "[INFO] Loading TLOG1..."

isql_exec "
load transaction ${DATABASE}
from '${TLOG1_DUMP}'
go
" || fail "TLOG1 recovery failed."

echo "[PASS] TLOG1 loaded."

###############################################################################
# LOAD TLOG2
###############################################################################

echo "[INFO] Loading TLOG2..."

isql_exec "
load transaction ${DATABASE}
from '${TLOG2_DUMP}'
go
" || fail "TLOG2 recovery failed."

echo "[PASS] TLOG2 loaded."

###############################################################################
# DO NOT LOAD TLOG3
###############################################################################

echo "[INFO] TLOG3 deliberately excluded."
echo "[INFO] Recovery stops at TLOG2."

###############################################################################
# ONLINE DATABASE
###############################################################################

echo "[INFO] Bringing recovered database online..."

isql_exec "
online database ${DATABASE}
go
" || fail "Unable to bring recovered database online."

echo "[PASS] Database online."

###############################################################################
# VALIDATION
###############################################################################

# Computation split from display: this used to print the scoreboard
# table WHILE computing FAILED (validate_order printed each row as it
# validated), so the table always appeared first, with the ASSESSMENT
# RESULT summary printed after it -- the reverse of what's wanted. Now
# validate_order only computes and stores each row; print_scoreboard
# renders them on demand, called once at the very end of each path
# (success or failure) instead of interleaved with the computation.
FAILED=0
SCOREBOARD_ROWS=()

order_count() {
    local order_id="$1"

    query_integer "
set nocount on
go

use ${DATABASE}
go

select count(*)
from customer_orders
where order_id=${order_id}
go
"
}

validate_order() {
    local order_id="$1"
    local expected="$2"

    local count
    local actual
    local status

    count="$(order_count "${order_id}")" ||
        fail "Unable to validate order ${order_id}."

    if [[ "${count}" -gt 0 ]]; then
        actual="Present"
    else
        actual="Absent"
    fi

    if [[ "${actual}" == "${expected}" ]]; then
        status="PASS"
    else
        status="FAIL"
        FAILED=$((FAILED + 1))
    fi

    SCOREBOARD_ROWS+=("$(printf "%-8s %-10s %-11s %s" "${order_id}" "${expected}" "${actual}" "${status}")")
}

validate_order 5001 Present
validate_order 5002 Present
validate_order 5003 Present
validate_order 9999 Present
validate_order 10000 Absent

print_scoreboard() {
    banner "CUSTOMER ORDER PITR SCOREBOARD"

    echo "Platform   : Sybase ASE"
    echo "Assessment : ${ASSESSMENT}"
    echo

    printf "%-8s %-10s %-11s %s\n" \
        "Order" \
        "Expected" \
        "Actual" \
        "Status"

    printf "%-8s %-10s %-11s %s\n" \
        "-----" \
        "--------" \
        "----------" \
        "------"

    local row
    for row in "${SCOREBOARD_ROWS[@]}"; do
        echo "${row}"
    done

    echo
    echo "=================================================="
    echo
}

###############################################################################
# CONTRACT RESULT
###############################################################################

BASELINE_FINAL="$(
    query_integer "
set nocount on
go

use ${DATABASE}
go

select count(*)
from customer_orders
where order_id in (5001,5002,5003)
go
"
)" || fail "Unable to calculate baseline result."

MARKER_FINAL="$(
    query_integer "
set nocount on
go

use ${DATABASE}
go

select count(*)
from customer_orders
where order_id=9999
go
"
)" || fail "Unable to calculate marker result."

POST_FINAL="$(
    query_integer "
set nocount on
go

use ${DATABASE}
go

select count(*)
from customer_orders
where order_id=10000
go
"
)" || fail "Unable to calculate post-PITR result."

if [[ "${BASELINE_FINAL}" == "3" ]]; then
    BASELINE_STATUS="recovered"
else
    BASELINE_STATUS="FAILED"
fi

if [[ "${MARKER_FINAL}" == "1" ]]; then
    MARKER_STATUS="recovered"
else
    MARKER_STATUS="FAILED"
fi

if [[ "${POST_FINAL}" == "0" ]]; then
    POST_PITR_STATUS="excluded"
else
    POST_PITR_STATUS="FAILED"
fi

if [[ "${FAILED}" -ne 0 ]]; then
    RECOVERY_STATUS="FAIL"
    print_scoreboard
    fail "Customer-order PITR contract failed."
fi

RECOVERY_STATUS="PASS"

###############################################################################
# SUCCESS
###############################################################################

write_result "PASS"

banner "ASSESSMENT RESULT : PASS"

echo "Platform   : Sybase ASE"
echo "Assessment : ${ASSESSMENT}"
echo "Runtime    : docker"
echo "Database   : ${DATABASE}"
echo
echo "Recovery contract:"
echo "  baseline orders       : recovered"
echo "  PITR marker 9999      : recovered"
echo "  post-PITR activity    : excluded"
echo
echo "Evidence:"
echo "  ${RESULT_FILE}"
echo
echo "Log:"
echo "  ${LOG_FILE}"
echo

print_scoreboard

exit 0
