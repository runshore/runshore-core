#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# SAP ASE Kubernetes Storage Convergence
#
# Purpose:
#   Converge and validate persistent storage and ASE physical devices required
#   by the Sybase migration-source platform.
#
# Responsibilities:
#   - Validate Kubernetes / Minikube availability
#   - Validate Sybase Deployment and Pod readiness
#   - Validate required PVCs
#   - Validate required PVC mount points
#   - Validate ASE SQL connectivity
#   - Ensure ASE "number of devices" has sufficient capacity
#   - Create missing ASE physical devices idempotently
#   - Preserve existing correctly configured devices
#   - Validate device names and physical paths
#
# DOES NOT:
#   - Create/drop assessmentdb
#   - Alter database allocations
#   - Create assessment schema
#   - Seed assessment data
#   - Run backup/PITR
#
# Logical database topology belongs to:
#   prepare_databases.sh
#
# Sybase role:
#   MIGRATION SOURCE ONLY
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

NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"

SYBASE_SERVER="${SYBASE_SERVER:-SYBASE}"
SYBASE_USER="${SYBASE_USER:-}"
# ASE login: from the environment when the caller sets it, otherwise from the
# Secret below (read in the "ASE LOGIN" step). No password is written here.
SYBASE_SECRET="${SYBASE_SECRET:-platform-sybase-credentials}"
SYBASE_PASSWORD="${SYBASE_PASSWORD:-}"
SYBASE_PROFILE="${SYBASE_PROFILE:-/opt/sap/SYBASE.sh}"

###############################################################################
# ASE DEVICE CAPACITY
###############################################################################

MIN_NUMBER_OF_DEVICES="${SYBASE_NUMBER_OF_DEVICES:-32}"

###############################################################################
# SYSTEM DATABASE DEVICES
#
# IMPORTANT:
#   These names match the devices already created in the live ASE instance.
#   Do not rename them or create parallel duplicate devices.
###############################################################################

SYSPROCS_DATA_DEVICE="${SYBASE_SYSPROCS_DATA_DEVICE:-sybsystemprocs_data_dev}"
SYSPROCS_LOG_DEVICE="${SYBASE_SYSPROCS_LOG_DEVICE:-sybsystemprocs_log_dev}"

SYSPROCS_DATA_PATH="${SYBASE_SYSPROCS_DATA_PATH:-/opt/sap/platform-system-data/sybsystemprocs_data.dat}"
SYSPROCS_LOG_PATH="${SYBASE_SYSPROCS_LOG_PATH:-/opt/sap/platform-system-log/sybsystemprocs_log.dat}"

SYSPROCS_DATA_SIZE="${SYBASE_SYSPROCS_DATA_SIZE:-256}"
SYSPROCS_LOG_SIZE="${SYBASE_SYSPROCS_LOG_SIZE:-128}"

###############################################################################

SYSTEMDB_DATA_DEVICE="${SYBASE_SYSTEMDB_DATA_DEVICE:-sybsystemdb_data_dev}"
SYSTEMDB_LOG_DEVICE="${SYBASE_SYSTEMDB_LOG_DEVICE:-sybsystemdb_log_dev}"

SYSTEMDB_DATA_PATH="${SYBASE_SYSTEMDB_DATA_PATH:-/opt/sap/platform-system-data/sybsystemdb_data.dat}"
SYSTEMDB_LOG_PATH="${SYBASE_SYSTEMDB_LOG_PATH:-/opt/sap/platform-system-log/sybsystemdb_log.dat}"

SYSTEMDB_DATA_SIZE="${SYBASE_SYSTEMDB_DATA_SIZE:-64}"
SYSTEMDB_LOG_SIZE="${SYBASE_SYSTEMDB_LOG_SIZE:-64}"

###############################################################################
# TEMPDB DEVICES
###############################################################################

TEMPDB_DATA_DEVICE="${SYBASE_TEMPDB_DATA_DEVICE:-tempdb_data_dev}"
TEMPDB_LOG_DEVICE="${SYBASE_TEMPDB_LOG_DEVICE:-tempdb_log_dev}"

TEMPDB_DATA_PATH="${SYBASE_TEMPDB_DATA_PATH:-/opt/sap/platform-temp-data/tempdb_data.dat}"
TEMPDB_LOG_PATH="${SYBASE_TEMPDB_LOG_PATH:-/opt/sap/platform-temp-log/tempdb_log.dat}"

TEMPDB_DATA_SIZE="${SYBASE_TEMPDB_DATA_SIZE:-512}"
TEMPDB_LOG_SIZE="${SYBASE_TEMPDB_LOG_SIZE:-256}"

###############################################################################
# ASSESSMENT DEVICES
###############################################################################

ASSESSMENT_DATA_DEVICE="${SYBASE_ASSESSMENT_DATA_DEVICE:-data_dev}"
ASSESSMENT_LOG_DEVICE="${SYBASE_ASSESSMENT_LOG_DEVICE:-log_dev}"

ASSESSMENT_DATA_PATH="${SYBASE_ASSESSMENT_DATA_PATH:-/opt/sap/platform-data/assessment_data.dat}"
ASSESSMENT_LOG_PATH="${SYBASE_ASSESSMENT_LOG_PATH:-/opt/sap/platform-log/assessment_log.dat}"

ASSESSMENT_DATA_SIZE="${SYBASE_ASSESSMENT_DATA_DEVICE_SIZE:-512}"
ASSESSMENT_LOG_SIZE="${SYBASE_ASSESSMENT_LOG_DEVICE_SIZE:-256}"

###############################################################################
# RUNSHORE JAVA APPLICATION DEVICES
#
# These devices belong exclusively to runshore_app.
# They use the two application PVC mounts and do not share the assessment
# database's existing data_dev or log_dev physical devices.
###############################################################################

RUNSHORE_APP_DATA_DEVICE="${SYBASE_RUNSHORE_APP_DATA_DEVICE:-runshore_app_data_dev}"
RUNSHORE_APP_LOG_DEVICE="${SYBASE_RUNSHORE_APP_LOG_DEVICE:-runshore_app_log_dev}"

RUNSHORE_APP_DATA_PATH="${SYBASE_RUNSHORE_APP_DATA_PATH:-/opt/sap/platform-app-data/runshore_app_data.dat}"
RUNSHORE_APP_LOG_PATH="${SYBASE_RUNSHORE_APP_LOG_PATH:-/opt/sap/platform-app-log/runshore_app_log.dat}"

RUNSHORE_APP_DATA_SIZE="${SYBASE_RUNSHORE_APP_DATA_DEVICE_SIZE:-512}"
RUNSHORE_APP_LOG_SIZE="${SYBASE_RUNSHORE_APP_LOG_DEVICE_SIZE:-256}"

###############################################################################
# REQUIRED KUBERNETES STORAGE
###############################################################################

REQUIRED_PVCS=(
    "sybase-master"        # dbplat-sybase-master-pvc
    "sybase-system-data"
    "sybase-system-log"
    "sybase-temp-data"
    "sybase-temp-log"
    "sybase-data"
    "sybase-log"
    "sybase-backup"
    "sybase-app-data"
    "sybase-app-log"
)

REQUIRED_MOUNTS=(
    "/opt/sap/platform-system-data"
    "/opt/sap/platform-system-log"
    "/opt/sap/platform-temp-data"
    "/opt/sap/platform-temp-log"
    "/opt/sap/platform-data"
    "/opt/sap/platform-log"
    "/opt/sap/platform-backup"
    "/opt/sap/platform-app-data"
    "/opt/sap/platform-app-log"
)


PLATFORM_DEVICE_PATHS=(
    "${SYSPROCS_DATA_PATH}"
    "${SYSPROCS_LOG_PATH}"
    "${SYSTEMDB_DATA_PATH}"
    "${SYSTEMDB_LOG_PATH}"
    "${TEMPDB_DATA_PATH}"
    "${TEMPDB_LOG_PATH}"
    "${ASSESSMENT_DATA_PATH}"
    "${ASSESSMENT_LOG_PATH}"
    "${RUNSHORE_APP_DATA_PATH}"
    "${RUNSHORE_APP_LOG_PATH}"
)

###############################################################################
# PVC CAPACITY REQUIREMENTS
###############################################################################

SYSTEM_DATA_REQUIRED_MIB="$((SYSPROCS_DATA_SIZE + SYSTEMDB_DATA_SIZE))"
SYSTEM_LOG_REQUIRED_MIB="$((SYSPROCS_LOG_SIZE + SYSTEMDB_LOG_SIZE))"

TEMP_DATA_REQUIRED_MIB="${TEMPDB_DATA_SIZE}"
TEMP_LOG_REQUIRED_MIB="${TEMPDB_LOG_SIZE}"

ASSESSMENT_DATA_REQUIRED_MIB="${ASSESSMENT_DATA_SIZE}"
ASSESSMENT_LOG_REQUIRED_MIB="${ASSESSMENT_LOG_SIZE}"

RUNSHORE_APP_DATA_REQUIRED_MIB="${RUNSHORE_APP_DATA_SIZE}"
RUNSHORE_APP_LOG_REQUIRED_MIB="${RUNSHORE_APP_LOG_SIZE}"

###############################################################################
# RUNTIME
###############################################################################

RUNTIME_DIR="${ROOT_DIR}/db-platform/sybase/runtime"
LOG_DIR="${RUNTIME_DIR}/logs"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
LOG_FILE="${LOG_DIR}/build_storage_kubernetes_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

POD=""

###############################################################################
# ERROR HANDLING
###############################################################################

on_error()
{
    local exit_code=$?

    trap - ERR

    echo
    echo "=================================================="
    echo " SYBASE KUBERNETES STORAGE CONVERGENCE FAILED"
    echo "=================================================="
    echo
    echo "[FAIL] Exit code : ${exit_code}"
    echo "[FAIL] Log       : ${LOG_FILE}"
    echo

    if command -v kubectl >/dev/null 2>&1
    then
        echo "[INFO] PVC state:"
        kubectl get pvc -n "${NAMESPACE}" 2>/dev/null || true

        echo
        echo "[INFO] Pod state:"
        kubectl get pods -n "${NAMESPACE}" 2>/dev/null || true
    fi

    exit "${exit_code}"
}

trap on_error ERR

###############################################################################
# HELPERS
###############################################################################

section()
{
    echo
    echo "=================================================="
    echo " $*"
    echo "=================================================="
    echo
}

###############################################################################
# quantity_to_mib
#
# Convert Kubernetes storage quantities into MiB.
#
# Supported:
#   Ki
#   Mi
#   Gi
#   Ti
#
# Examples:
#   512Mi -> 512
#   1Gi   -> 1024
#   2Gi   -> 2048
###############################################################################

quantity_to_mib()
{
    local quantity="$1"

    case "${quantity}" in
        *Ki)
            awk -v q="${quantity%Ki}" \
                'BEGIN { printf "%.0f\n", q / 1024 }'
            ;;

        *Mi)
            printf '%s\n' "${quantity%Mi}"
            ;;

        *Gi)
            awk -v q="${quantity%Gi}" \
                'BEGIN { printf "%.0f\n", q * 1024 }'
            ;;

        *Ti)
            awk -v q="${quantity%Ti}" \
                'BEGIN { printf "%.0f\n", q * 1024 * 1024 }'
            ;;

        *)
            echo "[FAIL] Unsupported Kubernetes storage quantity: ${quantity}" >&2
            return 1
            ;;
    esac
}

###############################################################################
# validate_pvc_capacity
###############################################################################

validate_pvc_capacity()
{
    local pvc="$1"
    local required_mib="$2"
    local purpose="$3"

    local capacity
    local capacity_mib

    capacity="$(
        kubectl get pvc \
            "${pvc}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.status.capacity.storage}'
    )"

    [[ -n "${capacity}" ]] || {
        echo "[FAIL] Unable to determine capacity for PVC:"
        echo "       ${pvc}"
        return 1
    }

    capacity_mib="$(
        quantity_to_mib "${capacity}"
    )"

    if (( capacity_mib < required_mib ))
    then
        echo
        echo "[FAIL] Insufficient Kubernetes storage capacity."
        echo
        echo "PVC              : ${pvc}"
        echo "Purpose          : ${purpose}"
        echo "PVC capacity     : ${capacity} (${capacity_mib} MiB)"
        echo "Required minimum : ${required_mib} MiB"
        echo
        echo "Increase the PVC capacity in:"
        echo "  db-platform/sybase/manifests/kubernetes/sybase.yaml"
        echo

        return 1
    fi

    echo "[PASS] ${pvc}"
    echo "       Capacity : ${capacity} (${capacity_mib} MiB)"
    echo "       Required : ${required_mib} MiB"
    echo "       Purpose  : ${purpose}"
}
###############################################################################
# ASE_REMOTE_RUNNER  (dbplat-ase-stdin-login)
#
# Runs inside the ASE container. Reads the password (first line of stdin), then
# the SQL (the rest of stdin) into a private temporary file, and runs isql as
# the sybase user. Nothing secret is passed as an argument to kubectl on this
# machine. Inside the container isql still takes the password as -P, the same
# as apps/sybase-java/execute_sql.sh (a known platform item).
###############################################################################

read -r -d '' ASE_REMOTE_RUNNER <<'REMOTE' || true
set -Eeuo pipefail
ase_user="$1"
ase_server="$2"
ase_profile="$3"
IFS= read -r ase_pw
sql_file="/tmp/platform-storage.sql"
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

###############################################################################
# run_ase_sql
#
# ASE/isql can emit server errors while still returning shell status 0.
#
# Therefore:
#   1. Capture complete isql output.
#   2. Preserve the actual kubectl/isql return code.
#   3. Print output.
#   4. Explicitly reject ASE Msg/CT-Library failure output.
#
# The known SCL warning is currently non-fatal because SQL connectivity
# succeeds despite it. We do not classify that warning alone as a failure.
###############################################################################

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
        echo
        echo "[FAIL] ASE SQL execution returned status ${rc}."
        return "${rc}"
    fi

    if printf '%s\n' "${output}" |
        grep -Eq '^Msg [0-9]+, Level (1[1-9]|[2-9][0-9]), State '
    then
        echo
        echo "[FAIL] ASE reported a server error."
        return 1
    fi

    if printf '%s\n' "${output}" |
        grep -Eqi \
            'ASE physical device validation failed|disk initialization failed|Unable to open device|Device .* does not exist'
    then
        echo
        echo "[FAIL] ASE reported a storage/device failure."
        return 1
    fi

    return 0
}

###############################################################################
# HEADER
###############################################################################

section "SYBASE ASE KUBERNETES STORAGE CONVERGENCE"

echo "Role       : migration-source"
echo "Namespace  : ${NAMESPACE}"
echo "Deployment : ${DEPLOYMENT}"
echo "Device cap : ${MIN_NUMBER_OF_DEVICES}"
echo

###############################################################################
# 1. KUBERNETES
###############################################################################

section "1/10 VALIDATING KUBERNETES"

command -v kubectl >/dev/null 2>&1 || {
    echo "[FAIL] kubectl is unavailable."
    exit 1
}

kubectl cluster-info >/dev/null 2>&1 || {
    echo "[FAIL] Kubernetes API is unavailable."
    exit 1
}

CURRENT_CONTEXT="$(
    kubectl config current-context 2>/dev/null || true
)"

echo "[INFO] Kubernetes context: ${CURRENT_CONTEXT}"

if [[ "${CURRENT_CONTEXT}" == "minikube" ]] || \
   [[ "${CURRENT_CONTEXT}" == minikube-* ]]
then
    command -v minikube >/dev/null 2>&1 || {
        echo "[FAIL] Minikube context detected but minikube CLI is unavailable."
        exit 1
    }

    MINIKUBE_STATUS="$(
        minikube status \
            --format='{{.Host}}' \
            2>/dev/null || true
    )"

    if [[ "${MINIKUBE_STATUS}" != "Running" ]]
    then
        echo "[FAIL] Minikube is not running."
        echo "       Current state: ${MINIKUBE_STATUS:-unknown}"
        exit 1
    fi

    echo "[PASS] Minikube is running."
fi

echo "[PASS] Kubernetes API available."

###############################################################################
# 2. DEPLOYMENT / POD
###############################################################################

section "2/10 VALIDATING ASE RUNTIME"

kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1 || {
    echo "[FAIL] Namespace does not exist: ${NAMESPACE}"
    exit 1
}

kubectl get deployment \
    "${DEPLOYMENT}" \
    -n "${NAMESPACE}" \
    >/dev/null 2>&1 || {
        echo "[FAIL] Deployment does not exist: ${DEPLOYMENT}"
        exit 1
    }

kubectl wait \
    --for=condition=Available \
    deployment/"${DEPLOYMENT}" \
    -n "${NAMESPACE}" \
    --timeout=300s \
    >/dev/null

# Discover the actual pod selector from the Deployment specification.
# This avoids assuming that the Deployment name is also an instance label.
POD_SELECTOR="$(
    kubectl get deployment "${DEPLOYMENT}" \
        -n "${NAMESPACE}" \
        -o json |
    python3 -c '
import json
import sys

deployment = json.load(sys.stdin)
labels = deployment.get("spec", {}).get("selector", {}).get("matchLabels", {})
if not labels:
    raise SystemExit("[FAIL] Deployment has no matchLabels selector.")
print(",".join(f"{key}={value}" for key, value in labels.items()))
'
)"

[[ -n "${POD_SELECTOR}" ]] || {
    echo "[FAIL] Unable to determine the Sybase Deployment pod selector."
    exit 1
}

echo "[INFO] Deployment pod selector: ${POD_SELECTOR}"

POD="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "${POD_SELECTOR}" \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}'
)"

[[ -n "${POD}" ]] || {
    echo "[FAIL] No running Sybase Pod discovered."
    exit 1
}

kubectl wait \
    --for=condition=Ready \
    pod/"${POD}" \
    -n "${NAMESPACE}" \
    --timeout=300s \
    >/dev/null

echo "[PASS] ASE Pod Ready: ${POD}"

###############################################################################
# ASE LOGIN  (dbplat-ase-login-from-secret)
#
# From the environment when the caller sets it (apps/sybase-java/
# deploy.sh does), otherwise from the platform Secret that
# db-platform/sybase/deploy/kubernetes/deploy.sh creates. No password is
# written in this script, and the values are never printed.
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
# 3. PVCs
###############################################################################

section "3/10 VALIDATING PERSISTENT VOLUMES"

for pvc in "${REQUIRED_PVCS[@]}"
do
    kubectl get pvc \
        "${pvc}" \
        -n "${NAMESPACE}" \
        >/dev/null 2>&1 || {
            echo "[FAIL] Required PVC does not exist: ${pvc}"
            exit 1
        }

    phase="$(
        kubectl get pvc \
            "${pvc}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.status.phase}'
    )"

    if [[ "${phase}" != "Bound" ]]
    then
        echo "[FAIL] PVC ${pvc} is not Bound."
        echo "       Current state: ${phase}"
        exit 1
    fi

    echo "[PASS] ${pvc}: Bound"
done

###############################################################################
# 4. PVC CAPACITY CONTRACT
###############################################################################

section "4/10 VALIDATING PVC CAPACITY CONTRACT"

validate_pvc_capacity \
    "sybase-system-data" \
    "${SYSTEM_DATA_REQUIRED_MIB}" \
    "sybsystemprocs DATA + sybsystemdb DATA"

validate_pvc_capacity \
    "sybase-system-log" \
    "${SYSTEM_LOG_REQUIRED_MIB}" \
    "sybsystemprocs LOG + sybsystemdb LOG"

validate_pvc_capacity \
    "sybase-temp-data" \
    "${TEMP_DATA_REQUIRED_MIB}" \
    "tempdb DATA"

validate_pvc_capacity \
    "sybase-temp-log" \
    "${TEMP_LOG_REQUIRED_MIB}" \
    "tempdb LOG"

validate_pvc_capacity \
    "sybase-data" \
    "${ASSESSMENT_DATA_REQUIRED_MIB}" \
    "assessment DATA"

validate_pvc_capacity \
    "sybase-log" \
    "${ASSESSMENT_LOG_REQUIRED_MIB}" \
    "assessment LOG"

validate_pvc_capacity \
    "sybase-app-data" \
    "${RUNSHORE_APP_DATA_REQUIRED_MIB}" \
    "RunShore Java application DATA"

validate_pvc_capacity \
    "sybase-app-log" \
    "${RUNSHORE_APP_LOG_REQUIRED_MIB}" \
    "RunShore Java application LOG"

echo
echo "[PASS] Kubernetes PVC capacity contract satisfied."

###############################################################################
# 5. MOUNT POINTS
###############################################################################

section "5/10 VALIDATING ASE STORAGE MOUNTS"

for mount in "${REQUIRED_MOUNTS[@]}"
do
    kubectl exec \
        -n "${NAMESPACE}" \
        "${POD}" \
        -c sybase \
        -- \
        test -d "${mount}" || {
            echo "[FAIL] Required storage mount missing:"
            echo "       ${mount}"
            exit 1
        }

    kubectl exec \
        -n "${NAMESPACE}" \
        "${POD}" \
        -c sybase \
        -- \
        su - sybase -c "test -w '${mount}'" || {
            echo "[FAIL] Storage mount is not writable by sybase:"
            echo "       ${mount}"
            exit 1
        }

    echo "[PASS] Writable: ${mount}"
done

###############################################################################
# 6. SQL CONNECTIVITY
###############################################################################

section "6/10 VALIDATING ASE SQL CONNECTIVITY"

run_ase_sql "
select @@servername
go

select 1
go
"

echo "[PASS] ASE SQL connectivity verified."

###############################################################################
# 7. ASE DEVICE CAPACITY
###############################################################################

section "7/10 CONVERGING ASE DEVICE CAPACITY"

run_ase_sql "
use master
go

print '===== CURRENT DEVICE CONFIGURATION ====='
go

sp_configure 'number of devices'
go

if
(
    select value
    from master..sysconfigures
    where config = 14
) < ${MIN_NUMBER_OF_DEVICES}
begin
    print 'Increasing number of devices to ${MIN_NUMBER_OF_DEVICES}'
    exec sp_configure 'number of devices', ${MIN_NUMBER_OF_DEVICES}
end
else
begin
    print 'number of devices already satisfies required capacity'
end
go

print '===== CONVERGED DEVICE CONFIGURATION ====='
go

sp_configure 'number of devices'
go
"

###############################################################################
# 8. DEVICE CONVERGENCE
###############################################################################

section "8/10 CONVERGING ASE PHYSICAL DEVICES"

# Device convergence is deliberately split into three idempotent states:
#
#   1. ASE metadata exists and matches the expected physical path:
#        validate and preserve the existing device.
#
#   2. ASE metadata is absent but the expected physical file already exists:
#        use DISK REINIT to restore the sysdevices metadata without
#        reinitialising/overwriting the existing physical device.
#
#   3. ASE metadata is absent and the physical file does not exist:
#        use DISK INIT to create the new ASE physical device.
#
# A device with an existing ASE name but an unexpected physical path is
# rejected. The convergence script must never silently repoint an existing
# database device.
#
# For an existing physical file, the current file size is used for DISK REINIT.
# This is important because DISK REINIT describes the existing device; it must
# not assume that the configured creation size is the current physical size.
#
# SAP ASE reference:
#   DISK REINIT rebuilds master..sysdevices for an existing device without
#   initialising the database device.
###############################################################################

DEVICE_NAMES=(
    "${SYSPROCS_DATA_DEVICE}"
    "${SYSPROCS_LOG_DEVICE}"
    "${SYSTEMDB_DATA_DEVICE}"
    "${SYSTEMDB_LOG_DEVICE}"
    "${TEMPDB_DATA_DEVICE}"
    "${TEMPDB_LOG_DEVICE}"
    "${ASSESSMENT_DATA_DEVICE}"
    "${ASSESSMENT_LOG_DEVICE}"
    "${RUNSHORE_APP_DATA_DEVICE}"
    "${RUNSHORE_APP_LOG_DEVICE}"
)

DEVICE_PATHS=(
    "${SYSPROCS_DATA_PATH}"
    "${SYSPROCS_LOG_PATH}"
    "${SYSTEMDB_DATA_PATH}"
    "${SYSTEMDB_LOG_PATH}"
    "${TEMPDB_DATA_PATH}"
    "${TEMPDB_LOG_PATH}"
    "${ASSESSMENT_DATA_PATH}"
    "${ASSESSMENT_LOG_PATH}"
    "${RUNSHORE_APP_DATA_PATH}"
    "${RUNSHORE_APP_LOG_PATH}"
)

DEVICE_SIZES=(
    "${SYSPROCS_DATA_SIZE}"
    "${SYSPROCS_LOG_SIZE}"
    "${SYSTEMDB_DATA_SIZE}"
    "${SYSTEMDB_LOG_SIZE}"
    "${TEMPDB_DATA_SIZE}"
    "${TEMPDB_LOG_SIZE}"
    "${ASSESSMENT_DATA_SIZE}"
    "${ASSESSMENT_LOG_SIZE}"
    "${RUNSHORE_APP_DATA_SIZE}"
    "${RUNSHORE_APP_LOG_SIZE}"
)

DEVICE_SQL="use master
go
"

for index in "${!DEVICE_NAMES[@]}"
do
    device_name="${DEVICE_NAMES[$index]}"
    device_path="${DEVICE_PATHS[$index]}"
    configured_size="${DEVICE_SIZES[$index]}"

    if kubectl exec \
        -n "${NAMESPACE}" \
        "${POD}" \
        -c sybase \
        -- \
        test -f "${device_path}" 2> >(grep -v '^command terminated with exit code 1$' >&2)   # runshore-quiet-device-probe-v1
    then
        file_bytes="$(
            kubectl exec \
                -n "${NAMESPACE}" \
                "${POD}" \
                -c sybase \
                -- \
                stat -c '%s' "${device_path}"
        )"

        [[ "${file_bytes}" =~ ^[0-9]+$ ]] || {
            echo "[FAIL] Unable to determine physical device size:"
            echo "       ${device_path}"
            exit 1
        }

        if (( file_bytes < 1048576 ))
        then
            echo "[FAIL] Existing ASE device file is smaller than 1 MiB:"
            echo "       ${device_path}"
            echo "       Bytes: ${file_bytes}"
            exit 1
        fi

        existing_size_mib=$((file_bytes / 1048576))

        if (( existing_size_mib < 1 ))
        then
            echo "[FAIL] Existing ASE device file has no usable MiB:"
            echo "       ${device_path}"
            exit 1
        fi

        DEVICE_SQL+="
-------------------------------------------------------------------------------
-- ${device_name}
-------------------------------------------------------------------------------

if exists
(
    select 1
    from master..sysdevices
    where name = '${device_name}'
)
begin
    if not exists
    (
        select 1
        from master..sysdevices
        where name = '${device_name}'
          and phyname = '${device_path}'
          and status & 2 = 2
    )
    begin
        raiserror 20000 'ASE device ${device_name} exists with an unexpected physical path or status'
    end
    else
    begin
        print '${device_name} already exists with expected path'
    end
end
else
begin
    print 'Reinitializing existing physical device ${device_name}'
    print 'Physical path: ${device_path}'
    print 'Physical size: ${existing_size_mib}M'

    disk reinit
        name = '${device_name}',
        physname = '${device_path}',
        size = '${existing_size_mib}M',
        dsync = true
end
go
"
    else
        DEVICE_SQL+="
-------------------------------------------------------------------------------
-- ${device_name}
-------------------------------------------------------------------------------

if exists
(
    select 1
    from master..sysdevices
    where name = '${device_name}'
)
begin
    if not exists
    (
        select 1
        from master..sysdevices
        where name = '${device_name}'
          and phyname = '${device_path}'
          and status & 2 = 2
    )
    begin
        raiserror 20000 'ASE device ${device_name} exists with an unexpected physical path or status'
    end
    else
    begin
        print '${device_name} already exists with expected path'
    end
end
else
begin
    print 'Creating new ASE physical device ${device_name}'

    disk init
        name = '${device_name}',
        physname = '${device_path}',
        size = '${configured_size}M',
        dsync = true
end
go
"
    fi
done

DEVICE_SQL+="
print '=================================================='
print ' ASE DEVICE CONVERGENCE COMPLETE'
print '=================================================='
go
"

run_ase_sql "${DEVICE_SQL}"

###############################################################################
# 9. DEVICE FILE OWNERSHIP
###############################################################################

section "9/10 CONVERGING ASE DEVICE FILE OWNERSHIP"

for device_path in "${PLATFORM_DEVICE_PATHS[@]}"
do
    kubectl exec \
        -n "${NAMESPACE}" \
        "${POD}" \
        -c sybase \
        -- \
        test -f "${device_path}" || {
            echo "[FAIL] ASE physical device file missing:"
            echo "       ${device_path}"
            exit 1
        }

    kubectl exec \
        -n "${NAMESPACE}" \
        "${POD}" \
        -c sybase \
        -- \
        chown sybase:sybase "${device_path}"

    kubectl exec \
        -n "${NAMESPACE}" \
        "${POD}" \
        -c sybase \
        -- \
        chmod 640 "${device_path}"

    kubectl exec \
        -n "${NAMESPACE}" \
        "${POD}" \
        -c sybase \
        -- \
        su - sybase -c "test -r '${device_path}' && test -w '${device_path}'" || {
            echo "[FAIL] ASE device is not accessible by sybase:"
            echo "       ${device_path}"
            exit 1
        }

    ownership="$(
        kubectl exec \
            -n "${NAMESPACE}" \
            "${POD}" \
            -c sybase \
            -- \
            stat -c '%U:%G %a' "${device_path}"
    )"

    if [[ "${ownership}" != "sybase:sybase 640" ]]
    then
        echo "[FAIL] Incorrect ASE device ownership:"
        echo "       ${device_path}"
        echo "       Expected: sybase:sybase 640"
        echo "       Actual  : ${ownership}"
        exit 1
    fi

    echo "[PASS] ${device_path}"
    echo "       ${ownership}"
done

echo
echo "[PASS] All platform ASE devices owned by sybase:sybase."

###############################################################################
# 10. HARD VALIDATION
###############################################################################

section "10/10 VALIDATING ASE DEVICE TOPOLOGY"

run_ase_sql "
use master
go

print '=================================================='
print ' PLATFORM ASE DEVICES'
print '=================================================='
go

select
    vdevno,
    name,
    phyname
from master..sysdevices
where status & 2 = 2
and name in
(
    '${SYSPROCS_DATA_DEVICE}',
    '${SYSPROCS_LOG_DEVICE}',
    '${SYSTEMDB_DATA_DEVICE}',
    '${SYSTEMDB_LOG_DEVICE}',
    '${TEMPDB_DATA_DEVICE}',
    '${TEMPDB_LOG_DEVICE}',
    '${ASSESSMENT_DATA_DEVICE}',
    '${ASSESSMENT_LOG_DEVICE}',
    '${RUNSHORE_APP_DATA_DEVICE}',
    '${RUNSHORE_APP_LOG_DEVICE}'
)
order by vdevno
go

declare @missing int
select @missing = 0


-------------------------------------------------------------------------------
-- Validate names AND paths.
-------------------------------------------------------------------------------

if not exists
(
    select 1
    from master..sysdevices
    where name = '${SYSPROCS_DATA_DEVICE}'
      and phyname = '${SYSPROCS_DATA_PATH}'
      and status & 2 = 2
)
begin
    print 'FAIL: ${SYSPROCS_DATA_DEVICE} missing or has incorrect path'
    select @missing = @missing + 1
end

if not exists
(
    select 1
    from master..sysdevices
    where name = '${SYSPROCS_LOG_DEVICE}'
      and phyname = '${SYSPROCS_LOG_PATH}'
      and status & 2 = 2
)
begin
    print 'FAIL: ${SYSPROCS_LOG_DEVICE} missing or has incorrect path'
    select @missing = @missing + 1
end

if not exists
(
    select 1
    from master..sysdevices
    where name = '${SYSTEMDB_DATA_DEVICE}'
      and phyname = '${SYSTEMDB_DATA_PATH}'
      and status & 2 = 2
)
begin
    print 'FAIL: ${SYSTEMDB_DATA_DEVICE} missing or has incorrect path'
    select @missing = @missing + 1
end

if not exists
(
    select 1
    from master..sysdevices
    where name = '${SYSTEMDB_LOG_DEVICE}'
      and phyname = '${SYSTEMDB_LOG_PATH}'
      and status & 2 = 2
)
begin
    print 'FAIL: ${SYSTEMDB_LOG_DEVICE} missing or has incorrect path'
    select @missing = @missing + 1
end

if not exists
(
    select 1
    from master..sysdevices
    where name = '${TEMPDB_DATA_DEVICE}'
      and phyname = '${TEMPDB_DATA_PATH}'
      and status & 2 = 2
)
begin
    print 'FAIL: ${TEMPDB_DATA_DEVICE} missing or has incorrect path'
    select @missing = @missing + 1
end

if not exists
(
    select 1
    from master..sysdevices
    where name = '${TEMPDB_LOG_DEVICE}'
      and phyname = '${TEMPDB_LOG_PATH}'
      and status & 2 = 2
)
begin
    print 'FAIL: ${TEMPDB_LOG_DEVICE} missing or has incorrect path'
    select @missing = @missing + 1
end

if not exists
(
    select 1
    from master..sysdevices
    where name = '${ASSESSMENT_DATA_DEVICE}'
      and phyname = '${ASSESSMENT_DATA_PATH}'
      and status & 2 = 2
)
begin
    print 'FAIL: ${ASSESSMENT_DATA_DEVICE} missing or has incorrect path'
    select @missing = @missing + 1
end

if not exists
(
    select 1
    from master..sysdevices
    where name = '${ASSESSMENT_LOG_DEVICE}'
      and phyname = '${ASSESSMENT_LOG_PATH}'
      and status & 2 = 2
)
begin
    print 'FAIL: ${ASSESSMENT_LOG_DEVICE} missing or has incorrect path'
    select @missing = @missing + 1
end

if not exists
(
    select 1
    from master..sysdevices
    where name = '${RUNSHORE_APP_DATA_DEVICE}'
      and phyname = '${RUNSHORE_APP_DATA_PATH}'
      and status & 2 = 2
)
begin
    print 'FAIL: ${RUNSHORE_APP_DATA_DEVICE} missing or has incorrect path'
    select @missing = @missing + 1
end

if not exists
(
    select 1
    from master..sysdevices
    where name = '${RUNSHORE_APP_LOG_DEVICE}'
      and phyname = '${RUNSHORE_APP_LOG_PATH}'
      and status & 2 = 2
)
begin
    print 'FAIL: ${RUNSHORE_APP_LOG_DEVICE} missing or has incorrect path'
    select @missing = @missing + 1
end

if @missing > 0
begin
    raiserror 20000 'ASE physical device validation failed'
end
else
begin
    print 'PASS: all required ASE physical devices exist on expected paths'
end
go
"

###############################################################################
# COMPLETE
###############################################################################

echo
echo "=================================================="
echo " SYBASE KUBERNETES STORAGE READY"
echo "=================================================="
echo
echo "Device capacity:"
echo "  number of devices    : >= ${MIN_NUMBER_OF_DEVICES}"
echo
echo "System:"
echo "  sybsystemprocs DATA  : ${SYSPROCS_DATA_DEVICE}"
echo "  sybsystemprocs LOG   : ${SYSPROCS_LOG_DEVICE}"
echo "  sybsystemdb DATA     : ${SYSTEMDB_DATA_DEVICE}"
echo "  sybsystemdb LOG      : ${SYSTEMDB_LOG_DEVICE}"
echo
echo "Temporary:"
echo "  tempdb DATA          : ${TEMPDB_DATA_DEVICE}"
echo "  tempdb LOG           : ${TEMPDB_LOG_DEVICE}"
echo
echo "Assessment:"
echo "  DATA                  : ${ASSESSMENT_DATA_DEVICE}"
echo "  DATA path             : ${ASSESSMENT_DATA_PATH}"
echo "  LOG                   : ${ASSESSMENT_LOG_DEVICE}"
echo "  LOG path              : ${ASSESSMENT_LOG_PATH}"
echo
echo "RunShore application:"
echo "  DATA                  : ${RUNSHORE_APP_DATA_DEVICE}"
echo "  DATA path             : ${RUNSHORE_APP_DATA_PATH}"
echo "  LOG                   : ${RUNSHORE_APP_LOG_DEVICE}"
echo "  LOG path              : ${RUNSHORE_APP_LOG_PATH}"
echo
echo "Log:"
echo "  ${LOG_FILE}"
echo
echo "[PASS] Sybase Kubernetes physical storage converged."
echo
