#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Sybase ASE Kubernetes Validation
#
# Validates:
#   - Kubernetes API
#   - Namespace
#   - Credentials Secret
#   - Deployment
#   - Pod readiness
#   - Service
#   - ASE SQL connectivity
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

# dbplat-disk-check: VALIDATE fails if a Kubernetes node disk is almost full
source "${ROOT_DIR}/platform/lib/k8s_disk_check.sh"
dbplat_check_node_disk || { echo "[FAIL] Kubernetes node disk almost full -- see above"; exit 1; }

cd "${ROOT_DIR}"

###############################################################################
# CONFIGURATION
###############################################################################

NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"
SERVICE="${SYBASE_SERVICE:-platform-sybase}"
SECRET="${SYBASE_SECRET:-platform-sybase-credentials}"

SYBASE_SERVER="${SYBASE_SERVER:-SYBASE}"
SYBASE_USER="${SYBASE_USER:-}"
# ASE login: from the environment when the caller sets it, otherwise from the
# Secret (read in the "ASE LOGIN" step). No password is written here.
SYBASE_PASSWORD="${SYBASE_PASSWORD:-}"
SYBASE_PROFILE="${SYBASE_PROFILE:-/opt/sap/SYBASE.sh}"

RUNTIME_DIR="${ROOT_DIR}/db-platform/sybase/runtime"
LOG_DIR="${RUNTIME_DIR}/logs"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
LOG_FILE="${LOG_DIR}/validate_kubernetes_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# ERROR HANDLING
###############################################################################

on_error()
{
    local exit_code=$?

    echo
    echo "=================================================="
    echo " SYBASE KUBERNETES VALIDATION FAILED"
    echo "=================================================="
    echo
    echo "[FAIL] Exit code: ${exit_code}"
    echo "[FAIL] Log      : ${LOG_FILE}"
    echo

    kubectl get pods -n "${NAMESPACE}" 2>/dev/null || true

    exit "${exit_code}"
}

trap on_error ERR

###############################################################################
# BANNER
###############################################################################

echo
echo "=================================================="
echo " SYBASE ASE KUBERNETES VALIDATION"
echo "=================================================="
echo

###############################################################################
# 1
###############################################################################

echo "[1/7] Validating prerequisites..."

command -v kubectl >/dev/null 2>&1 || {
    echo "[FAIL] kubectl unavailable."
    exit 1
}

kubectl cluster-info >/dev/null 2>&1 || {
    echo "[FAIL] Kubernetes API unavailable."
    exit 1
}

echo "[PASS] Kubernetes available."

###############################################################################
# 2
###############################################################################

echo
echo "[2/7] Validating namespace..."

kubectl get namespace "${NAMESPACE}" >/dev/null

echo "[PASS] Namespace exists."

###############################################################################
# 3
###############################################################################

echo
echo "[3/7] Validating credentials..."

kubectl get secret "${SECRET}" \
    -n "${NAMESPACE}" \
    >/dev/null

echo "[PASS] Credentials Secret exists."

###############################################################################
# ASE LOGIN  (dbplat-ase-login-from-secret)
#
# From the environment when the caller sets it, otherwise from the platform
# Secret that db-platform/sybase/deploy/kubernetes/deploy.sh creates. No
# password is written in this script, and the values are never printed.
###############################################################################

ase_secret_field()
{
    kubectl get secret "${SECRET}" \
        -n "${NAMESPACE}" \
        -o jsonpath="{.data.$1}" 2>/dev/null |
        python3 -c 'import base64,sys; sys.stdout.write(base64.b64decode(sys.stdin.buffer.read()).decode())'
}

if [[ -n "${SYBASE_PASSWORD}" ]]
then
    echo "[INFO] ASE login taken from the environment (not shown)."
else
    echo "[INFO] ASE login read from Secret ${SECRET} (not shown)."
    SYBASE_PASSWORD="$(ase_secret_field password || true)"
    if [[ -z "${SYBASE_USER}" ]]
    then
        SYBASE_USER="$(ase_secret_field username || true)"
    fi
fi

SYBASE_USER="${SYBASE_USER:-sa}"

if [[ -z "${SYBASE_PASSWORD}" ]]
then
    echo "[FAIL] No ASE password: set SYBASE_PASSWORD, or create Secret ${SECRET}"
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
sql_file="/tmp/platform-ase-validation.sql"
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
# 4
###############################################################################

echo
echo "[4/7] Validating Deployment..."

kubectl get deployment "${DEPLOYMENT}" \
    -n "${NAMESPACE}" \
    >/dev/null

AVAILABLE="$(
    kubectl get deployment "${DEPLOYMENT}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.status.availableReplicas}'
)"

if [[ "${AVAILABLE:-0}" -lt 1 ]]
then
    echo "[FAIL] Sybase Deployment has no available replicas."
    exit 1
fi

echo "[PASS] Deployment available."

###############################################################################
# 5
###############################################################################

echo
echo "[5/7] Validating Pod..."

# FIX: previously omitted 2>/dev/null || true on this command
# substitution. kubectl's jsonpath engine errors with "array index out
# of bounds" when indexing .items[0] against an empty pod list -- with
# set -Eeuo pipefail and this script's own `trap on_error ERR`, that
# failing substitution triggers on_error immediately (which itself
# calls exit), meaning the [[ -n "${POD}" ]] check two lines below was
# real code but unreachable in the exact case it exists to catch. Same
# proven fix already used in the Postgres/MySQL/MongoDB assessment and
# validate scripts in this repo.
POD="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l app.kubernetes.io/instance=platform-sybase \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

[[ -n "${POD}" ]] || {
    echo "[FAIL] Sybase Pod not found."
    exit 1
}

kubectl wait \
    --namespace "${NAMESPACE}" \
    --for=condition=Ready \
    "pod/${POD}" \
    --timeout=300s

echo "[PASS] Pod Ready: ${POD}"

###############################################################################
# 6
###############################################################################

echo
echo "[6/7] Validating Service..."

kubectl get service "${SERVICE}" \
    -n "${NAMESPACE}" \
    >/dev/null

SERVICE_PORT="$(
    kubectl get service "${SERVICE}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.spec.ports[0].port}'
)"

if [[ "${SERVICE_PORT}" != "5000" ]]
then
    echo "[FAIL] Unexpected ASE Service port: ${SERVICE_PORT}"
    exit 1
fi

ENDPOINTS="$(
    kubectl get endpoints "${SERVICE}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.subsets[*].addresses[*].ip}'
)"

[[ -n "${ENDPOINTS}" ]] || {
    echo "[FAIL] Sybase Service has no endpoints."
    exit 1
}

echo "[PASS] Service and endpoints available."

###############################################################################
# 7
###############################################################################

echo
echo "[7/7] Validating ASE SQL connectivity..."

# The password and the SQL travel to the pod on stdin (password first),
# so neither appears on a command line on this machine.
{
    printf '%s\n' "${SYBASE_PASSWORD}"
    printf '%s\n' "select @@servername
go
select @@version
go
select 1
go"
} |
kubectl exec -i \
    -n "${NAMESPACE}" \
    "${POD}" \
    -c sybase \
    -- \
    bash -c "${ASE_REMOTE_RUNNER}" ase-sql-runner \
        "${SYBASE_USER}" "${SYBASE_SERVER}" "${SYBASE_PROFILE}"

echo
echo "[PASS] ASE SQL connectivity verified."

###############################################################################
# SUMMARY
###############################################################################

echo
echo "=================================================="
echo " SYBASE KUBERNETES VALIDATION PASSED"
echo "=================================================="
echo
echo "Role       : migration-source"
echo "Namespace  : ${NAMESPACE}"
echo "Deployment : ${DEPLOYMENT}"
echo "Pod        : ${POD}"
echo "Service    : ${SERVICE}"
echo "Endpoint   : ${SERVICE}.${NAMESPACE}.svc.cluster.local:5000"
echo
echo "[PASS] Sybase migration source is accessible."
echo
