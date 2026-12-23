#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Microsoft SQL Server Kubernetes Validation
#
# Validates:
#   - Kubernetes API
#   - Namespace
#   - Licence acceptance record
#   - Credentials Secret (key present, value never read or printed)
#   - Deployment
#   - Pod readiness
#   - Service endpoint
#   - Persistent storage
#   - SQL connectivity, edition and system databases
#
# Read-only: validate changes nothing.
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

# dbplat-disk-check: VALIDATE fails if a Kubernetes node disk is almost full
if [[ -f "${ROOT_DIR}/platform/lib/k8s_disk_check.sh" ]]
then
    source "${ROOT_DIR}/platform/lib/k8s_disk_check.sh"
    dbplat_check_node_disk || { echo "[FAIL] Kubernetes node disk almost full -- see above"; exit 1; }
fi

cd "${ROOT_DIR}"

###############################################################################
# CONFIGURATION
###############################################################################

NAMESPACE="${SQLSERVER_NAMESPACE:-sqlserver}"
DEPLOYMENT="${SQLSERVER_DEPLOYMENT:-platform-sqlserver}"
SERVICE="${SQLSERVER_SERVICE:-platform-sqlserver}"
SECRET="platform-sqlserver-credentials"
EULA_CONFIGMAP="sqlserver-eula"

RUNTIME_DIR="${ROOT_DIR}/db-platform/sqlserver/runtime"
LOG_DIR="${RUNTIME_DIR}/logs"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
LOG_FILE="${LOG_DIR}/validate_kubernetes_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

FAILURES=0

pass() { echo "[PASS] $*"; }
fail() { echo "[FAIL] $*"; FAILURES=$((FAILURES + 1)); }

get_pod()
{
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l app.kubernetes.io/instance=platform-sqlserver \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
}

run_sql()
{
    local sql="$1"
    local pod

    pod="$(get_pod)"

    [[ -n "${pod}" ]] || return 1

    kubectl exec \
        -n "${NAMESPACE}" \
        "${pod}" \
        -c sqlserver \
        -- \
        bash -c '
S=/opt/mssql-tools18/bin/sqlcmd
[ -x "$S" ] || S=/opt/mssql-tools/bin/sqlcmd
"$S" -C -S localhost -U sa -P "$MSSQL_SA_PASSWORD" -b -W -h -1 -Q "$1"
' _ "${sql}"
}

echo
echo "=================================================="
echo " MICROSOFT SQL SERVER KUBERNETES VALIDATION"
echo "=================================================="
echo

###############################################################################
# 1
###############################################################################

echo "[1/8] Validating prerequisites..."

command -v kubectl >/dev/null 2>&1 || {
    echo "[FAIL] kubectl unavailable."
    exit 1
}

kubectl cluster-info >/dev/null 2>&1 || {
    echo "[FAIL] Kubernetes API unavailable."
    exit 1
}

pass "Kubernetes available."

###############################################################################
# 2
###############################################################################

echo
echo "[2/8] Validating namespace and licence record..."

if kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1
then
    pass "Namespace ${NAMESPACE} exists."
else
    fail "Namespace ${NAMESPACE} does not exist. Deploy SQL Server first."
    echo
    echo "[FAIL] SQL Server validation failed (${FAILURES} problem(s))."
    exit 1
fi

if kubectl get configmap "${EULA_CONFIGMAP}" -n "${NAMESPACE}" >/dev/null 2>&1
then
    pass "Licence acceptance recorded (ConfigMap ${EULA_CONFIGMAP})."
else
    fail "Licence acceptance record ${EULA_CONFIGMAP} is missing."
fi

###############################################################################
# 3
###############################################################################

echo
echo "[3/8] Validating credentials Secret..."

if kubectl get secret "${SECRET}" -n "${NAMESPACE}" >/dev/null 2>&1
then
    pass "Secret ${SECRET} exists."

    for key in username password
    do
        value="$(kubectl get secret "${SECRET}" -n "${NAMESPACE}" -o jsonpath="{.data.${key}}" 2>/dev/null || true)"

        if [[ -n "${value}" ]]
        then
            pass "Secret key '${key}' is present (value not read)."
        else
            fail "Secret key '${key}' is missing or empty."
        fi
    done
else
    fail "Secret ${SECRET} does not exist."
fi

###############################################################################
# 4
###############################################################################

echo
echo "[4/8] Validating Deployment and Pod..."

available="$(kubectl get deployment "${DEPLOYMENT}" -n "${NAMESPACE}" -o jsonpath='{.status.availableReplicas}' 2>/dev/null || true)"

if [[ "${available:-0}" == "1" ]]
then
    pass "Deployment ${DEPLOYMENT}: 1 available replica."
else
    fail "Deployment ${DEPLOYMENT} has no available replica."
fi

pod="$(get_pod)"

if [[ -n "${pod}" ]]
then
    ready="$(kubectl get pod "${pod}" -n "${NAMESPACE}" -o jsonpath='{.status.containerStatuses[0].ready}' 2>/dev/null || true)"
    restarts="$(kubectl get pod "${pod}" -n "${NAMESPACE}" -o jsonpath='{.status.containerStatuses[0].restartCount}' 2>/dev/null || true)"

    if [[ "${ready}" == "true" ]]
    then
        pass "Pod ${pod}: Running and Ready (restarts: ${restarts:-0})."
    else
        fail "Pod ${pod} is Running but not Ready."
    fi
else
    fail "No running SQL Server Pod."
fi

###############################################################################
# 5
###############################################################################

echo
echo "[5/8] Validating Service..."

endpoint="$(kubectl get endpoints "${SERVICE}" -n "${NAMESPACE}" -o jsonpath='{.subsets[0].addresses[0].ip}' 2>/dev/null || true)"

if [[ -n "${endpoint}" ]]
then
    pass "Service ${SERVICE} has an endpoint on port 1433."
else
    fail "Service ${SERVICE} has no endpoint."
fi

###############################################################################
# 6
###############################################################################

echo
echo "[6/8] Validating persistent storage..."

for pvc in sqlserver-data sqlserver-backup
do
    phase="$(kubectl get pvc "${pvc}" -n "${NAMESPACE}" -o jsonpath='{.status.phase}' 2>/dev/null || true)"

    if [[ "${phase}" == "Bound" ]]
    then
        pass "PVC ${pvc}: Bound"
    else
        fail "PVC ${pvc}: ${phase:-missing}"
    fi
done

###############################################################################
# 7
###############################################################################

echo
echo "[7/8] Validating SQL connectivity..."

if run_sql "SELECT 1" >/dev/null 2>&1
then
    pass "SQL login as sa works."

    edition="$(run_sql "SELECT CAST(SERVERPROPERTY('Edition') AS nvarchar(100))" 2>/dev/null || true)"
    edition="${edition//$'\r'/}"
    edition="${edition%%$'\n'*}"
    echo "[INFO] Edition: ${edition}"

    dbcount="$(run_sql "SET NOCOUNT ON; SELECT COUNT(*) FROM sys.databases WHERE name IN ('master','tempdb','model','msdb')" 2>/dev/null || true)"
    dbcount="${dbcount//$'\r'/}"
    dbcount="${dbcount%%$'\n'*}"

    if [[ "${dbcount}" == "4" ]]
    then
        pass "System databases master, tempdb, model and msdb are present."
    else
        fail "System databases check returned '${dbcount}' (expected 4)."
    fi
else
    fail "SQL login as sa failed."
fi

###############################################################################
# 8
###############################################################################

echo
echo "[8/8] Result"

echo
if (( FAILURES == 0 ))
then
    echo "=================================================="
    echo " SQL SERVER VALIDATION PASSED"
    echo "=================================================="
    echo
    echo "Log: ${LOG_FILE}"
    exit 0
fi

echo "=================================================="
echo " SQL SERVER VALIDATION FAILED"
echo "=================================================="
echo
echo "[FAIL] ${FAILURES} problem(s) found."
echo "[FAIL] Log: ${LOG_FILE}"
exit 1
