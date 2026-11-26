#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# SAP ASE Kubernetes - Recover Missing Physical Device Catalog Entries
#
# PURPOSE:
#   Restore missing master..sysdevices entries for existing PVC-backed ASE
#   device files after the ephemeral master database/catalog has been reset.
#
# SAFETY:
#   - NEVER executes disk init.
#   - Executes disk reinit only when the named sysdevices entry is absent.
#   - Verifies the physical file exists before issuing disk reinit.
#   - Uses the established prepare_databases.sh ASE SQL execution pattern.
#   - Fails closed on unexpected physical file sizes.
#
# IMPORTANT:
#   This script restores physical device catalog entries only.
#   It does NOT recreate databases or system database allocations.
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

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

RUNTIME_DIR="${ROOT_DIR}/db-platform/sybase/runtime"
LOG_DIR="${RUNTIME_DIR}/logs"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
LOG_FILE="${LOG_DIR}/recover_devices_kubernetes_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

POD=""

###############################################################################
# DEVICE CONTRACT
#
# Names/paths:
#   prepare_databases.sh confirms the eight logical device names.
#   build_storage.sh defines these Kubernetes physical paths and sizes.
#
# Reinit size:
#   These are the established device sizes for the existing files. We also
#   verify the actual file size in the pod before issuing DISK REINIT.
#
# SAP ASE disk reinit:
#   name, physname and size are required for this recovery form.
#   vdevno is optional in the SAP ASE syntax; it is deliberately omitted
#   rather than inventing a virtual device number.
#   dsync=true matches the repository's existing disk-device configuration.
###############################################################################

DEVICE_NAMES=(
    "sybsystemprocs_data_dev"
    "sybsystemprocs_log_dev"
    "sybsystemdb_data_dev"
    "sybsystemdb_log_dev"
    "tempdb_data_dev"
    "tempdb_log_dev"
    "data_dev"
    "log_dev"
)

DEVICE_PATHS=(
    "/opt/sap/platform-system-data/sybsystemprocs_data.dat"
    "/opt/sap/platform-system-log/sybsystemprocs_log.dat"
    "/opt/sap/platform-system-data/sybsystemdb_data.dat"
    "/opt/sap/platform-system-log/sybsystemdb_log.dat"
    "/opt/sap/platform-temp-data/tempdb_data.dat"
    "/opt/sap/platform-temp-log/tempdb_log.dat"
    "/opt/sap/platform-data/assessment_data.dat"
    "/opt/sap/platform-log/assessment_log.dat"
)

DEVICE_SIZES_MB=(
    "256"
    "128"
    "128"
    "64"
    "256"
    "128"
    "512"
    "256"
)

###############################################################################
# ERROR HANDLING
###############################################################################

on_error()
{
    local exit_code=$?

    trap - ERR

    echo
    echo "=================================================="
    echo " SYBASE ASE DEVICE RECOVERY FAILED"
    echo "=================================================="
    echo
    echo "[FAIL] Exit code : ${exit_code}"
    echo "[FAIL] Log       : ${LOG_FILE}"
    echo

    exit "${exit_code}"
}

trap on_error ERR

###############################################################################
# HELPERS
###############################################################################

get_pod()
{
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l app.kubernetes.io/instance="${DEPLOYMENT}" \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}'
}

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
sql_file="/tmp/platform-device-recovery.sql"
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

run_ase_sql()
{
    local sql="$1"
    local output
    local rc

    set +e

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
    )"

    rc=$?

    set -e

    printf '%s\n' "${output}"

    if (( rc != 0 ))
    then
        echo "[FAIL] ASE SQL execution returned ${rc}."
        return "${rc}"
    fi

    if printf '%s\n' "${output}" |
        grep -Eq '^Msg [0-9]+, Level (1[1-9]|[2-9][0-9]), State '
    then
        echo "[FAIL] ASE reported a server error."
        return 1
    fi

    return 0
}

###############################################################################
# HEADER
###############################################################################

echo
echo "=================================================="
echo " SYBASE ASE PHYSICAL DEVICE RECOVERY"
echo "=================================================="
echo
echo "Namespace  : ${NAMESPACE}"
echo "Deployment : ${DEPLOYMENT}"
echo "Operation  : DISK REINIT ONLY"
echo "Operation  : DISK INIT FORBIDDEN"
echo

###############################################################################
# STEP 1 - DISCOVER POD
###############################################################################

echo "[1/5] Discovering running Sybase Pod..."

POD="$(get_pod)"

[[ -n "${POD}" ]] || {
    echo "[FAIL] No running Sybase Pod discovered."
    exit 1
}

echo "[PASS] Sybase Pod: ${POD}"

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
# STEP 2 - VERIFY PHYSICAL FILES
###############################################################################

echo
echo "[2/5] Verifying existing PVC-backed device files..."

for index in "${!DEVICE_NAMES[@]}"
do
    device_name="${DEVICE_NAMES[$index]}"
    device_path="${DEVICE_PATHS[$index]}"
    expected_mb="${DEVICE_SIZES_MB[$index]}"

    echo
    echo "[INFO] ${device_name}"
    echo "       Path          : ${device_path}"
    echo "       Expected size : ${expected_mb}M"

    if ! kubectl exec \
        -n "${NAMESPACE}" \
        "${POD}" \
        -c sybase \
        -- \
        test -f "${device_path}"
    then
        echo "[FAIL] Physical device file does not exist:"
        echo "       ${device_path}"
        exit 1
    fi

    file_bytes="$(
        kubectl exec \
            -n "${NAMESPACE}" \
            "${POD}" \
            -c sybase \
            -- \
            stat -c '%s' "${device_path}"
    )"

    [[ "${file_bytes}" =~ ^[0-9]+$ ]] || {
        echo "[FAIL] Could not determine physical file size:"
        echo "       ${device_path}"
        exit 1
    }

    (( file_bytes % 1048576 == 0 )) || {
        echo "[FAIL] Physical file size is not an exact MiB boundary:"
        echo "       ${device_path}"
        echo "       bytes=${file_bytes}"
        exit 1
    }

    actual_mb=$((file_bytes / 1048576))

    echo "       Actual size   : ${actual_mb}M"

    if [[ "${actual_mb}" != "${expected_mb}" ]]
    then
        echo "[FAIL] Physical file size does not match the established device contract."
        echo "       Refusing DISK REINIT."
        exit 1
    fi

    echo "[PASS] Existing physical file verified."
done

###############################################################################
# STEP 3 - REBUILD SYSDEVICES
###############################################################################

echo
echo "[3/5] Rebuilding missing ASE sysdevices entries with DISK REINIT..."

run_ase_sql "
use master
go

print '=================================================='
print ' SYBASE ASE DEVICE RECOVERY'
print '=================================================='
go
"

for index in "${!DEVICE_NAMES[@]}"
do
    device_name="${DEVICE_NAMES[$index]}"
    device_path="${DEVICE_PATHS[$index]}"
    device_size="${DEVICE_SIZES_MB[$index]}M"

    echo
    echo "--------------------------------------------------"
    echo "Device: ${device_name}"
    echo "Path  : ${device_path}"
    echo "Size  : ${device_size}"
    echo "--------------------------------------------------"

    run_ase_sql "
use master
go

if exists
(
    select 1
    from master..sysdevices
    where name = '${device_name}'
      and status & 2 = 2
)
begin
    print 'PASS: ${device_name} already exists'
end
else
begin
    print 'RECOVERING: ${device_name}'
    print 'Physical path: ${device_path}'
    print 'Physical size: ${device_size}'

    disk reinit
        name = '${device_name}',
        physname = '${device_path}',
        size = '${device_size}',
        dsync = true

    print 'PASS: ${device_name} reinitialized'
end
go
"

done

###############################################################################
# STEP 4 - VERIFY CATALOG
###############################################################################

echo
echo "[4/5] Verifying recovered ASE device catalog..."

run_ase_sql "
use master
go

declare @failures int
select @failures = 0

print '=================================================='
print ' RECOVERED ASE PHYSICAL DEVICES'
print '=================================================='
go

if not exists
(
    select 1
    from master..sysdevices
    where name = 'sybsystemprocs_data_dev'
      and phyname = '/opt/sap/platform-system-data/sybsystemprocs_data.dat'
      and status & 2 = 2
)
begin
    print 'FAIL: sybsystemprocs_data_dev recovery validation failed'
    select @failures = @failures + 1
end
else
begin
    print 'PASS: sybsystemprocs_data_dev'
end

if not exists
(
    select 1
    from master..sysdevices
    where name = 'sybsystemprocs_log_dev'
      and phyname = '/opt/sap/platform-system-log/sybsystemprocs_log.dat'
      and status & 2 = 2
)
begin
    print 'FAIL: sybsystemprocs_log_dev recovery validation failed'
    select @failures = @failures + 1
end
else
begin
    print 'PASS: sybsystemprocs_log_dev'
end

if not exists
(
    select 1
    from master..sysdevices
    where name = 'sybsystemdb_data_dev'
      and phyname = '/opt/sap/platform-system-data/sybsystemdb_data.dat'
      and status & 2 = 2
)
begin
    print 'FAIL: sybsystemdb_data_dev recovery validation failed'
    select @failures = @failures + 1
end
else
begin
    print 'PASS: sybsystemdb_data_dev'
end

if not exists
(
    select 1
    from master..sysdevices
    where name = 'sybsystemdb_log_dev'
      and phyname = '/opt/sap/platform-system-log/sybsystemdb_log.dat'
      and status & 2 = 2
)
begin
    print 'FAIL: sybsystemdb_log_dev recovery validation failed'
    select @failures = @failures + 1
end
else
begin
    print 'PASS: sybsystemdb_log_dev'
end

if not exists
(
    select 1
    from master..sysdevices
    where name = 'tempdb_data_dev'
      and phyname = '/opt/sap/platform-temp-data/tempdb_data.dat'
      and status & 2 = 2
)
begin
    print 'FAIL: tempdb_data_dev recovery validation failed'
    select @failures = @failures + 1
end
else
begin
    print 'PASS: tempdb_data_dev'
end

if not exists
(
    select 1
    from master..sysdevices
    where name = 'tempdb_log_dev'
      and phyname = '/opt/sap/platform-temp-log/tempdb_log.dat'
      and status & 2 = 2
)
begin
    print 'FAIL: tempdb_log_dev recovery validation failed'
    select @failures = @failures + 1
end
else
begin
    print 'PASS: tempdb_log_dev'
end

if not exists
(
    select 1
    from master..sysdevices
    where name = 'data_dev'
      and phyname = '/opt/sap/platform-data/assessment_data.dat'
      and status & 2 = 2
)
begin
    print 'FAIL: data_dev recovery validation failed'
    select @failures = @failures + 1
end
else
begin
    print 'PASS: data_dev'
end

if not exists
(
    select 1
    from master..sysdevices
    where name = 'log_dev'
      and phyname = '/opt/sap/platform-log/assessment_log.dat'
      and status & 2 = 2
)
begin
    print 'FAIL: log_dev recovery validation failed'
    select @failures = @failures + 1
end
else
begin
    print 'PASS: log_dev'
end

if @failures > 0
begin
    raiserror 20000 'ASE physical device recovery validation failed'
end
else
begin
    print 'PASS: all eight ASE physical devices are registered'
end
go
"

###############################################################################
# STEP 5 - CHECK DATABASE CATALOG ONLY
###############################################################################

echo
echo "[5/5] Checking whether assessmentdb remains in the ASE master catalog..."

run_ase_sql "
use master
go

if exists
(
    select 1
    from master..sysdatabases
    where name = 'assessmentdb'
)
begin
    print 'PASS: assessmentdb remains in master..sysdatabases'
end
else
begin
    print 'INFO: assessmentdb is not present in master..sysdatabases'
    print 'INFO: Physical device recovery is complete, but assessmentdb data'
    print 'INFO: cannot yet be declared queryable through ASE metadata.'
end
go
"

echo
echo "=================================================="
echo " SYBASE ASE DEVICE RECOVERY COMPLETE"
echo "=================================================="
echo
echo "The eight physical device catalog entries have been"
echo "processed using DISK REINIT only."
echo
echo "No DISK INIT command is present in this recovery script."
echo
echo "Next validation:"
echo "  SCOPE=kubernetes bash db-platform/sybase/deploy/kubernetes/prepare_databases.sh"
echo
echo "Do not declare the assessment recovered until the"
echo "preparation and end-to-end assessment both pass."
echo
echo "Log:"
echo "  ${LOG_FILE}"
echo
