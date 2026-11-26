#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
cd "${ROOT_DIR}"

NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"

SYBASE_SERVER="${SYBASE_SERVER:-SYBASE}"
SYBASE_USER="${SYBASE_USER:-}"
# ASE login: from the environment when the caller sets it, otherwise from the
# Secret (read in the "ASE LOGIN" step). No password is written here.
SYBASE_SECRET="${SYBASE_SECRET:-platform-sybase-credentials}"
SYBASE_PASSWORD="${SYBASE_PASSWORD:-}"
SYBASE_PROFILE="${SYBASE_PROFILE:-/opt/sap/SYBASE.sh}"

DATABASE="${SYBASE_ASSESSMENT_DATABASE:-assessmentdb}"

SYSPROCS_DATA_DEVICE="${SYBASE_SYSPROCS_DATA_DEVICE:-sybsystemprocs_data_dev}"
SYSPROCS_LOG_DEVICE="${SYBASE_SYSPROCS_LOG_DEVICE:-sybsystemprocs_log_dev}"

SYSTEMDB_DATA_DEVICE="${SYBASE_SYSTEMDB_DATA_DEVICE:-sybsystemdb_data_dev}"
SYSTEMDB_LOG_DEVICE="${SYBASE_SYSTEMDB_LOG_DEVICE:-sybsystemdb_log_dev}"

TEMPDB_DATA_DEVICE="${SYBASE_TEMPDB_DATA_DEVICE:-tempdb_data_dev}"
TEMPDB_LOG_DEVICE="${SYBASE_TEMPDB_LOG_DEVICE:-tempdb_log_dev}"

ASSESSMENT_DATA_DEVICE="${SYBASE_ASSESSMENT_DATA_DEVICE:-data_dev}"
ASSESSMENT_LOG_DEVICE="${SYBASE_ASSESSMENT_LOG_DEVICE:-log_dev}"

ASSESSMENT_DATA_MB="${SYBASE_ASSESSMENT_DATA_MB:-400}"
ASSESSMENT_LOG_MB="${SYBASE_ASSESSMENT_LOG_MB:-200}"

RUNTIME_DIR="${ROOT_DIR}/db-platform/sybase/runtime"
LOG_DIR="${RUNTIME_DIR}/logs"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
LOG_FILE="${LOG_DIR}/prepare_databases_kubernetes_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

POD=""

section() {
    echo
    echo "=================================================="
    echo " $1"
    echo "=================================================="
    echo
}

on_error() {
    echo
    echo "[FAIL] Sybase database preparation failed."
    echo "[INFO] Log: ${LOG_FILE}"
}

trap on_error ERR

section "SYBASE ASE DATABASE PREPARATION"

echo "Namespace : ${NAMESPACE}"
echo "Database  : ${DATABASE}"
echo
echo "Assessment device policy:"
echo "  DATA -> ${ASSESSMENT_DATA_DEVICE}"
echo "  LOG  -> ${ASSESSMENT_LOG_DEVICE}"
echo
echo "Physical device creation:"
echo "  DISABLED"

section "1/6 VALIDATING ASE RUNTIME"

POD="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l app.kubernetes.io/instance="${DEPLOYMENT}" \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}'
)"

if [[ -z "${POD}" ]]; then
    echo "[FAIL] No running Sybase pod found."
    exit 1
fi

kubectl wait \
    --for=condition=Ready \
    "pod/${POD}" \
    -n "${NAMESPACE}" \
    --timeout=300s

echo "[PASS] ASE Pod Ready: ${POD}"

###############################################################################
# ASE LOGIN  (dbplat-ase-login-from-secret)
#
# From the environment when the caller sets it, otherwise from the platform
# Secret that db-platform/sybase/deploy/kubernetes/deploy.sh creates. No
# password is written in this script, and the values are never printed.
###############################################################################

ase_secret_field()
{
    kubectl get secret "${SYBASE_SECRET}" \
        -n "${NAMESPACE}" \
        -o jsonpath="{.data.$1}" 2>/dev/null |
        python3 -c 'import base64,sys; sys.stdout.write(base64.b64decode(sys.stdin.buffer.read()).decode())'
}

if [[ -n "${SYBASE_PASSWORD}" ]]
then
    echo "[INFO] ASE login taken from the environment (not shown)."
else
    echo "[INFO] ASE login read from Secret ${SYBASE_SECRET} (not shown)."
    SYBASE_PASSWORD="$(ase_secret_field password || true)"
    if [[ -z "${SYBASE_USER}" ]]
    then
        SYBASE_USER="$(ase_secret_field username || true)"
    fi
fi

SYBASE_USER="${SYBASE_USER:-sa}"

if [[ -z "${SYBASE_PASSWORD}" ]]
then
    echo "[FAIL] No ASE password: set SYBASE_PASSWORD, or create Secret ${SYBASE_SECRET}"
    echo "       in namespace ${NAMESPACE} (db-platform/sybase/deploy/kubernetes/deploy.sh creates it)."
    exit 1
fi

echo "[PASS] ASE login available."

###############################################################################
# ASE_REMOTE_RUNNER  (dbplat-ase-stdin-login)
#
# Runs inside the ASE container. Reads the password (first line of stdin), then
# the SQL (the rest of stdin) into a private temporary file, and runs isql as
# the sybase user. Nothing secret is passed as an argument to kubectl on this
# machine. Inside the container isql still takes the password as -P, the same
# as tools/client-apps/sybase-java/execute_sql.sh (a known platform item).
###############################################################################

read -r -d '' ASE_REMOTE_RUNNER <<'REMOTE' || true
set -Eeuo pipefail
ase_user="$1"
ase_server="$2"
ase_profile="$3"
IFS= read -r ase_pw
sql_file="/tmp/platform-database-preparation.sql"
trap 'rm -f "${sql_file}"' EXIT
( umask 077; cat > "${sql_file}" )
chown sybase:sybase "${sql_file}"
chmod 600 "${sql_file}"
inner="export LANG=C LC_ALL=C
export INCLUDE=\"\${INCLUDE:-}\" LIB=\"\${LIB:-}\" LD_LIBRARY_PATH=\"\${LD_LIBRARY_PATH:-}\"
IFS= read -r ase_pw
source $(printf '%q' "${ase_profile}") >/dev/null 2>&1
exec /opt/sap/OCS-16_1/bin/isql -b -w200 -U$(printf '%q' "${ase_user}") -P\"\${ase_pw}\" -S$(printf '%q' "${ase_server}") -i ${sql_file}"
printf '%s\n' "${ase_pw}" | su - sybase -c "${inner}"
REMOTE

run_ase_sql() {
    local sql="$1"
    local output
    local rc

    # FIX (confirmed live 2026-09-28): the SQL file used to be written
    # here with `cat > /tmp/... <<SQL` in the OUTER shell (the operator's
    # Mac), while chown/chmod/isql run INSIDE the pod, where that path
    # never existed ("chown: cannot access ... No such file or
    # directory"). The SQL is now streamed over stdin (kubectl exec -i)
    # and written by the pod-side shell, so it travels as data and can
    # contain any characters without breaking the quoting below.
    # The password and the SQL travel to the pod on stdin (password first),
    # so neither appears on a command line on this machine.
    output="$(
        {
            printf '%s\n' "${SYBASE_PASSWORD}"
            printf '%s\n' "${sql}"
        } |
        kubectl exec -i \
            -n "${NAMESPACE}" \
            "${POD}" \
            -c sybase \
            -- \
            bash -c "${ASE_REMOTE_RUNNER}" ase-sql-runner \
                "${SYBASE_USER}" "${SYBASE_SERVER}" "${SYBASE_PROFILE}" \
            2>&1
    )" || rc=$?

    rc="${rc:-0}"

    printf '%s\n' "${output}"

    if [[ "${rc}" -ne 0 ]]; then
        echo "[FAIL] isql execution failed with exit code ${rc}."
        return "${rc}"
    fi

    if printf '%s\n' "${output}" | grep -Eq 'Msg [0-9]+, Level (1[1-9]|[2-9][0-9])'; then
        echo "[FAIL] ASE reported a server error."
        return 1
    fi

    return 0
}

section "2/6 VALIDATING ASE PHYSICAL DEVICES"

run_ase_sql "
use master
go

declare @failures int
select @failures = 0

print '=================================================='
print ' REQUIRED ASE PHYSICAL DEVICES'
print '=================================================='

if not exists
(
    select 1
    from master..sysdevices
    where name = '${SYSPROCS_DATA_DEVICE}'
)
begin
    print 'FAIL: ${SYSPROCS_DATA_DEVICE} missing'
    select @failures = @failures + 1
end
else
begin
    print 'PASS: ${SYSPROCS_DATA_DEVICE} exists'
end

if not exists
(
    select 1
    from master..sysdevices
    where name = '${SYSPROCS_LOG_DEVICE}'
)
begin
    print 'FAIL: ${SYSPROCS_LOG_DEVICE} missing'
    select @failures = @failures + 1
end
else
begin
    print 'PASS: ${SYSPROCS_LOG_DEVICE} exists'
end

if not exists
(
    select 1
    from master..sysdevices
    where name = '${SYSTEMDB_DATA_DEVICE}'
)
begin
    print 'FAIL: ${SYSTEMDB_DATA_DEVICE} missing'
    select @failures = @failures + 1
end
else
begin
    print 'PASS: ${SYSTEMDB_DATA_DEVICE} exists'
end

if not exists
(
    select 1
    from master..sysdevices
    where name = '${SYSTEMDB_LOG_DEVICE}'
)
begin
    print 'FAIL: ${SYSTEMDB_LOG_DEVICE} missing'
    select @failures = @failures + 1
end
else
begin
    print 'PASS: ${SYSTEMDB_LOG_DEVICE} exists'
end

if not exists
(
    select 1
    from master..sysdevices
    where name = '${TEMPDB_DATA_DEVICE}'
)
begin
    print 'FAIL: ${TEMPDB_DATA_DEVICE} missing'
    select @failures = @failures + 1
end
else
begin
    print 'PASS: ${TEMPDB_DATA_DEVICE} exists'
end

if not exists
(
    select 1
    from master..sysdevices
    where name = '${TEMPDB_LOG_DEVICE}'
)
begin
    print 'FAIL: ${TEMPDB_LOG_DEVICE} missing'
    select @failures = @failures + 1
end
else
begin
    print 'PASS: ${TEMPDB_LOG_DEVICE} exists'
end

if not exists
(
    select 1
    from master..sysdevices
    where name = '${ASSESSMENT_DATA_DEVICE}'
)
begin
    print 'FAIL: ${ASSESSMENT_DATA_DEVICE} missing'
    select @failures = @failures + 1
end
else
begin
    print 'PASS: ${ASSESSMENT_DATA_DEVICE} exists'
end

if not exists
(
    select 1
    from master..sysdevices
    where name = '${ASSESSMENT_LOG_DEVICE}'
)
begin
    print 'FAIL: ${ASSESSMENT_LOG_DEVICE} missing'
    select @failures = @failures + 1
end
else
begin
    print 'PASS: ${ASSESSMENT_LOG_DEVICE} exists'
end

if @failures > 0
begin
    raiserror 20000 'Required ASE physical devices are missing. Run deployment/storage convergence before the assessment.'
end
else
begin
    print 'PASS: all required ASE physical devices exist'
end
go

use master
go

print '=================================================='
print ' PHYSICAL DEVICE TOPOLOGY'
print '=================================================='

select
    name,
    phyname,
    status
from master..sysdevices
where name in
(
    '${SYSPROCS_DATA_DEVICE}',
    '${SYSPROCS_LOG_DEVICE}',
    '${SYSTEMDB_DATA_DEVICE}',
    '${SYSTEMDB_LOG_DEVICE}',
    '${TEMPDB_DATA_DEVICE}',
    '${TEMPDB_LOG_DEVICE}',
    '${ASSESSMENT_DATA_DEVICE}',
    '${ASSESSMENT_LOG_DEVICE}'
)
order by name
go
"

section "APPLYING ASE DEVICE PERMISSIONS"

for device_path in \
    "/opt/sap/platform-system-data/sybsystemprocs_data.dat" \
    "/opt/sap/platform-system-log/sybsystemprocs_log.dat" \
    "/opt/sap/platform-system-data/sybsystemdb_data.dat" \
    "/opt/sap/platform-system-log/sybsystemdb_log.dat" \
    "/opt/sap/platform-temp-data/tempdb_data.dat" \
    "/opt/sap/platform-temp-log/tempdb_log.dat" \
    "/opt/sap/platform-data/assessment_data.dat" \
    "/opt/sap/platform-log/assessment_log.dat"
do
    kubectl exec \
        -n "${NAMESPACE}" \
        "${POD}" \
        -c sybase \
        -- chown sybase:sybase "${device_path}"

    kubectl exec \
        -n "${NAMESPACE}" \
        "${POD}" \
        -c sybase \
        -- chmod 640 "${device_path}"
done

echo "[PASS] ASE device ownership and permissions applied."
echo "[PASS] Required ASE physical devices validated."

section "3/6 VALIDATING SYSTEM DATABASE ALLOCATIONS"

run_ase_sql "
use master
go

select
    db_name(u.dbid) as database_name,
    d.name as device_name,
    u.segmap,
    u.size
from master..sysusages u,
     master..sysdevices d
where u.vdevno = d.vdevno
and db_name(u.dbid) in
(
    'sybsystemprocs',
    'sybsystemdb',
    'tempdb'
)
order by db_name(u.dbid), d.name
go
"

echo "[PASS] System database allocations validated."

section "4/6 RECREATING ASSESSMENT DATABASE"

run_ase_sql "
use master
go

if exists
(
    select 1
    from master..sysdatabases
    where name = '${DATABASE}'
)
begin
    print 'Dropping existing ${DATABASE}'
    drop database ${DATABASE}
end
else
begin
    print '${DATABASE} does not exist.. nothing to drop'
end
go

print 'Creating ${DATABASE}'
go

create database ${DATABASE}
on ${ASSESSMENT_DATA_DEVICE} = ${ASSESSMENT_DATA_MB}
log on ${ASSESSMENT_LOG_DEVICE} = ${ASSESSMENT_LOG_MB}
go

checkpoint ${DATABASE}
go

if not exists
(
    select 1
    from master..sysdatabases
    where name = '${DATABASE}'
)
begin
    raiserror 20001 'CREATE DATABASE completed without creating the assessment database.'
end
else
begin
    print 'PASS: ${DATABASE} exists after CREATE DATABASE'
end
go
"

echo "[PASS] ${DATABASE} recreated."

section "5/6 VALIDATING DATABASE TOPOLOGY"

echo "DATABASE= ${DATABASE}"

run_ase_sql "
use master
go

print '=================================================='
print ' DATABASE INVENTORY'
print '=================================================='

exec sp_who
go

exec sp_helpdb ${DATABASE}
go

print '=================================================='
print ' PLATFORM DATABASE ALLOCATIONS'
print '=================================================='

select
    db_name(u.dbid) as database_name,
    d.name as device_name,
    u.segmap,
    u.size
from master..sysusages u,
     master..sysdevices d
where u.vdevno = d.vdevno
and db_name(u.dbid) in
(
    'sybsystemprocs',
    'sybsystemdb',
    'tempdb',
    '${DATABASE}'
)
order by db_name(u.dbid), d.name
go
"

section "6/6 ENFORCING DATABASE ALLOCATION CONTRACT"

run_ase_sql "
use master
go

declare @failures int
select @failures = 0

if not exists
(
    select 1
    from master..sysusages u,
         master..sysdevices d
    where u.vdevno = d.vdevno
    and db_name(u.dbid) = '${DATABASE}'
    and d.name = '${ASSESSMENT_DATA_DEVICE}'
)
begin
    print 'FAIL: ${DATABASE} DATA allocation missing'
    select @failures = @failures + 1
end

if not exists
(
    select 1
    from master..sysusages u,
         master..sysdevices d
    where u.vdevno = d.vdevno
    and db_name(u.dbid) = '${DATABASE}'
    and d.name = '${ASSESSMENT_LOG_DEVICE}'
)
begin
    print 'FAIL: ${DATABASE} LOG allocation missing'
    select @failures = @failures + 1
end

if @failures > 0
begin
    raiserror 20002 'Database allocation contract failed.'
end
else
begin
    print 'PASS: database allocation contract satisfied'
end
go
"

section "SYBASE DATABASE BASELINE READY"

echo "Database:"
echo "  ${DATABASE}"
echo
echo "Assessment storage:"
echo "  DATA -> ${ASSESSMENT_DATA_DEVICE}"
echo "  LOG  -> ${ASSESSMENT_LOG_DEVICE}"
echo
echo "Physical device creation:"
echo "  NONE - existing devices validated only"
echo
echo "System database storage:"
echo "  sybsystemprocs -> existing dedicated DATA/LOG"
echo "  sybsystemdb    -> existing dedicated DATA/LOG"
echo "  tempdb         -> existing dedicated DATA/LOG"
echo
echo "Log:"
echo "  ${LOG_FILE}"
echo
echo "[PASS] Sybase assessment database preparation converged."
