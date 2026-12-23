#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Microsoft SQL Server Kubernetes Deployment
#
# Purpose:
#   Deploy Microsoft SQL Server (Linux container) as a Kubernetes-hosted
#   database platform on the local k3s cluster.
#
# Properties:
#   - Idempotent: a second run changes nothing (same pod, same Secret, same data)
#   - Creates the credentials Secret only when it does not exist yet, so a
#     rerun never changes the sa password
#   - Never prints the sa password; it reaches Kubernetes on stdin only
#   - Licence: the Microsoft licence terms must be accepted explicitly
#     (prompt, or SQLSERVER_ACCEPT_EULA=Y set by the person running this).
#     Acceptance is recorded in the ConfigMap "sqlserver-eula" in the namespace
#   - PVC-backed data and backup storage (default storage class)
#   - Waits for SQL readiness
#
# Edition:
#   Developer (SQLSERVER_PID). Developer edition is licensed for
#   development and test only, not for production.
#
# User databases (for example assessmentdb) are intentionally NOT created
# here; they belong to assessment and workload.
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

NAMESPACE="${SQLSERVER_NAMESPACE:-sqlserver}"
DEPLOYMENT="${SQLSERVER_DEPLOYMENT:-platform-sqlserver}"
SERVICE="${SQLSERVER_SERVICE:-platform-sqlserver}"

# The manifest names these two objects; they are not configurable on purpose.
SECRET="platform-sqlserver-credentials"
EULA_CONFIGMAP="sqlserver-eula"

IMAGE="${SQLSERVER_IMAGE:-mcr.microsoft.com/mssql/server:2022-latest}"
EDITION="${SQLSERVER_PID:-Developer}"
MEMORY_LIMIT_MB="${SQLSERVER_MEMORY_LIMIT_MB:-2048}"
ROLLOUT_TIMEOUT="${SQLSERVER_ROLLOUT_TIMEOUT:-900s}"

SQLSERVER_USER="sa"
EULA_URL="https://go.microsoft.com/fwlink/?linkid=857698"

MANIFEST="${ROOT_DIR}/db-platform/sqlserver/manifests/kubernetes/sqlserver.yaml"

RUNTIME_DIR="${ROOT_DIR}/db-platform/sqlserver/runtime"
LOG_DIR="${RUNTIME_DIR}/logs"

mkdir -p "${LOG_DIR}"

# Decided before output is redirected into the log below: a person at a terminal can be asked
# the licence question; a run with no terminal (the UI, a scheduler) cannot.
INTERACTIVE="no"
[[ -t 0 && -t 1 ]] && INTERACTIVE="yes"

TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
LOG_FILE="${LOG_DIR}/deploy_kubernetes_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# INPUT CHECKS (values are placed into the manifest, so they are restricted)
###############################################################################

[[ "${IMAGE}" =~ ^[A-Za-z0-9._/:@-]+$ ]] || {
    echo "[FAIL] SQLSERVER_IMAGE contains unexpected characters."
    exit 1
}

case "${EDITION}" in
    Developer|Express) ;;
    *)
        echo "[FAIL] SQLSERVER_PID must be Developer or Express (got: ${EDITION})."
        exit 1
        ;;
esac

[[ "${MEMORY_LIMIT_MB}" =~ ^[0-9]+$ ]] && (( MEMORY_LIMIT_MB >= 2048 )) || {
    echo "[FAIL] SQLSERVER_MEMORY_LIMIT_MB must be a number of at least 2048 (SQL Server minimum)."
    exit 1
}

###############################################################################
# ERROR HANDLING
###############################################################################

on_error()
{
    local exit_code=$?

    echo
    echo "=================================================="
    echo " SQL SERVER KUBERNETES DEPLOYMENT FAILED"
    echo "=================================================="
    echo
    echo "[FAIL] Exit code: ${exit_code}"
    echo "[FAIL] Log      : ${LOG_FILE}"
    echo

    kubectl get pvc -n "${NAMESPACE}" 2>/dev/null || true

    echo
    kubectl get pods -n "${NAMESPACE}" 2>/dev/null || true

    echo
    echo "[INFO] Recent events:"
    kubectl get events -n "${NAMESPACE}" --sort-by=.lastTimestamp 2>/dev/null | tail -8 || true

    local pod

    pod="$(
        kubectl get pods \
            -n "${NAMESPACE}" \
            -l app.kubernetes.io/instance=platform-sqlserver \
            -o jsonpath='{.items[0].metadata.name}' \
            2>/dev/null || true
    )"

    if [[ -n "${pod}" ]]
    then
        echo
        echo "[INFO] Recent SQL Server logs:"
        kubectl logs -n "${NAMESPACE}" "${pod}" --tail=40 2>/dev/null || true
    fi

    exit "${exit_code}"
}

trap on_error ERR

###############################################################################
# HELPERS
###############################################################################

render_manifest()
{
    sed \
        -e "s#__SQLSERVER_IMAGE__#${IMAGE}#g" \
        -e "s#__SQLSERVER_PID__#${EDITION}#g" \
        -e "s#__SQLSERVER_MEMORY_LIMIT_MB__#${MEMORY_LIMIT_MB}#g" \
        "${MANIFEST}"
}

get_pod()
{
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l app.kubernetes.io/instance=platform-sqlserver \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
}

# The sa password stays inside the pod: the shell in the container reads it from
# its own environment, so it is never an argument on this machine.
run_sql()
{
    local sql="$1"
    local pod

    pod="$(get_pod)"

    [[ -n "${pod}" ]] || {
        echo "[FAIL] No running SQL Server Pod discovered."
        return 1
    }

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

sql_ready()
{
    run_sql "SELECT 1" >/dev/null 2>&1
}

wait_for_sql()
{
    local attempt

    echo "[INFO] Waiting for SQL Server readiness..."

    for ((attempt=1; attempt<=150; attempt++))
    do
        if sql_ready
        then
            echo "[PASS] SQL Server connectivity verified."
            return 0
        fi

        if (( attempt % 15 == 0 ))
        then
            echo "[INFO] Still waiting for SQL Server (${attempt}/150)..."
        fi

        sleep 2
    done

    echo "[FAIL] SQL Server did not become ready."
    return 1
}

password_is_strong()
{
    local pw="$1" classes=0

    (( ${#pw} >= 8 )) || return 1
    [[ "${pw}" =~ [A-Z] ]] && classes=$((classes + 1))
    [[ "${pw}" =~ [a-z] ]] && classes=$((classes + 1))
    [[ "${pw}" =~ [0-9] ]] && classes=$((classes + 1))
    [[ "${pw}" =~ [^A-Za-z0-9] ]] && classes=$((classes + 1))
    (( classes >= 3 ))
}

###############################################################################
# BANNER
###############################################################################

echo
echo "=================================================="
echo " MICROSOFT SQL SERVER KUBERNETES DEPLOYMENT"
echo "=================================================="
echo
echo "Namespace  : ${NAMESPACE}"
echo "Deployment : ${DEPLOYMENT}"
echo "Image      : ${IMAGE}"
echo "Edition    : ${EDITION}"
echo "Memory cap : ${MEMORY_LIMIT_MB} MB"
echo

###############################################################################
# STEP 1
###############################################################################

echo "[1/9] Validating prerequisites..."

command -v kubectl >/dev/null 2>&1 || {
    echo "[FAIL] kubectl is not installed."
    exit 1
}

kubectl cluster-info >/dev/null 2>&1 || {
    echo "[FAIL] Kubernetes API is unavailable."
    exit 1
}

[[ -f "${MANIFEST}" ]] || {
    echo "[FAIL] SQL Server Kubernetes manifest not found:"
    echo "       ${MANIFEST}"
    exit 1
}

# dbplat-disk-check: DEPLOY stops early if a Kubernetes node disk is almost full
if [[ -f "${ROOT_DIR}/platform/lib/k8s_disk_check.sh" ]]
then
    source "${ROOT_DIR}/platform/lib/k8s_disk_check.sh"
    dbplat_check_node_disk || {
        echo "[FAIL] Kubernetes node disk almost full -- see above"
        exit 1
    }
fi

render_manifest |
kubectl apply \
    --dry-run=client \
    -n "${NAMESPACE}" \
    -f - \
    >/dev/null

echo "[PASS] Kubernetes prerequisites validated."
echo "[PASS] SQL Server manifest validated."

###############################################################################
# STEP 2
###############################################################################

echo
echo "[2/9] Checking the SQL Server image source..."

CURRENT_CONTEXT="$(kubectl config current-context 2>/dev/null || true)"

echo "[INFO] Kubernetes context: ${CURRENT_CONTEXT}"
echo "[INFO] The image is pulled from the Microsoft Container Registry by the node runtime on first start."
echo "[INFO] Image: ${IMAGE} (the first pull is large and can take several minutes)"

if command -v getent >/dev/null 2>&1 && ! getent hosts mcr.microsoft.com >/dev/null 2>&1
then
    echo "[WARN] mcr.microsoft.com does not resolve from this machine; the pull will fail unless the image is already on the node."
fi

###############################################################################
# STEP 3
###############################################################################

echo
echo "[3/9] Converging namespace..."

kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1 || \
    kubectl create namespace "${NAMESPACE}"

echo "[PASS] Namespace ready."

###############################################################################
# STEP 4
###############################################################################

echo
echo "[4/9] Microsoft SQL Server licence terms..."

if kubectl get configmap "${EULA_CONFIGMAP}" -n "${NAMESPACE}" >/dev/null 2>&1
then
    echo "[PASS] Licence terms already accepted for this deployment (ConfigMap ${EULA_CONFIGMAP})."
else
    echo "[INFO] SQL Server ${EDITION} edition is subject to the Microsoft licence terms:"
    echo "       ${EULA_URL}"
    echo "[INFO] Developer edition is licensed for development and test only, not for production."

    accepted="no"

    if [[ "${SQLSERVER_ACCEPT_EULA:-}" == "Y" ]]
    then
        echo "[INFO] SQLSERVER_ACCEPT_EULA=Y is set by the person running this deployment."
        accepted="yes"
    elif [[ "${INTERACTIVE}" == "yes" ]]
    then
        printf '%s' "Do you accept the Microsoft SQL Server licence terms and want to continue? (Type y and Enter. Do not paste other commands while this waits.) "
        read -r answer
        [[ "${answer}" == "y" ]] && accepted="yes"
    fi

    if [[ "${accepted}" != "yes" ]]
    then
        echo "[FAIL] The Microsoft SQL Server licence terms were not accepted, so nothing was deployed."
        echo "       Read ${EULA_URL}, then run this again and answer y,"
        echo "       or set SQLSERVER_ACCEPT_EULA=Y yourself if you accept the terms."
        exit 1
    fi

    kubectl create configmap "${EULA_CONFIGMAP}" \
        -n "${NAMESPACE}" \
        --from-literal=ACCEPT_EULA=Y \
        --from-literal=edition="${EDITION}" \
        --from-literal=accepted-at="$(date -u '+%Y-%m-%dT%H:%M:%SZ')" \
        --dry-run=client -o yaml |
    kubectl apply -f -

    echo "[PASS] Licence acceptance recorded (ConfigMap ${EULA_CONFIGMAP})."
fi

###############################################################################
# STEP 5
###############################################################################

echo
echo "[5/9] Converging SQL Server credentials Secret..."

if kubectl get secret "${SECRET}" -n "${NAMESPACE}" >/dev/null 2>&1
then
    echo "[PASS] Credentials Secret ${SECRET} already exists; kept unchanged."
else
    SQLSERVER_PASSWORD="${SQLSERVER_SA_PASSWORD:-}"

    if [[ -n "${SQLSERVER_PASSWORD}" ]]
    then
        password_is_strong "${SQLSERVER_PASSWORD}" || {
            echo "[FAIL] SQLSERVER_SA_PASSWORD does not meet SQL Server rules"
            echo "       (at least 8 characters, and 3 of: upper case, lower case, digit, symbol)."
            exit 1
        }
        echo "[INFO] Using the sa password supplied in SQLSERVER_SA_PASSWORD."
    else
        generated="$(openssl rand -base64 48 | tr -dc 'A-Za-z0-9' | head -c 24 || true)"

        (( ${#generated} == 24 )) || {
            echo "[FAIL] Could not generate a password (openssl unavailable?)."
            exit 1
        }

        SQLSERVER_PASSWORD="Rs1${generated}"
        echo "[INFO] Generated a strong sa password (not printed)."
    fi

    # The Secret is built as YAML on stdin (values base64-encoded) and applied with
    # "kubectl apply -f -", so the password is never an argument on this machine.
    {
        echo "apiVersion: v1"
        echo "kind: Secret"
        echo "metadata:"
        echo "  name: ${SECRET}"
        echo "  namespace: ${NAMESPACE}"
        echo "type: Opaque"
        echo "data:"
        echo "  username: $(printf '%s' "${SQLSERVER_USER}" | base64 | tr -d '\n')"
        echo "  password: $(printf '%s' "${SQLSERVER_PASSWORD}" | base64 | tr -d '\n')"
    } |
    kubectl apply -f -

    unset SQLSERVER_PASSWORD

    echo "[PASS] Credentials Secret ${SECRET} created."
fi

###############################################################################
# STEP 6
###############################################################################

echo
echo "[6/9] Deploying SQL Server and persistent storage..."

render_manifest |
kubectl apply -n "${NAMESPACE}" -f -

kubectl rollout status \
    "deployment/${DEPLOYMENT}" \
    -n "${NAMESPACE}" \
    --timeout="${ROLLOUT_TIMEOUT}"

echo "[PASS] Deployment rolled out."

###############################################################################
# STEP 7
###############################################################################

echo
echo "[7/9] Validating SQL Server..."

wait_for_sql

# First line of each answer only; plain shell string handling (no pipe into head, so pipefail stays quiet).
out="$(run_sql "SELECT CAST(SERVERPROPERTY('Edition') AS nvarchar(100))")"
out="${out//$'\r'/}"
SERVER_EDITION="${out%%$'\n'*}"

out="$(run_sql "SELECT CAST(SERVERPROPERTY('ProductVersion') AS nvarchar(50))")"
out="${out//$'\r'/}"
SERVER_VERSION="${out%%$'\n'*}"

echo "[INFO] Edition : ${SERVER_EDITION}"
echo "[INFO] Version : ${SERVER_VERSION}"

if [[ "${SERVER_EDITION}" != *"${EDITION}"* ]]
then
    echo "[WARN] Reported edition does not contain '${EDITION}'."
fi

###############################################################################
# STEP 8
###############################################################################

echo
echo "[8/9] Validating persistent storage..."

for pvc in sqlserver-data sqlserver-backup
do
    phase="$(
        kubectl get pvc "${pvc}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.status.phase}'
    )"

    if [[ "${phase}" != "Bound" ]]
    then
        echo "[FAIL] PVC ${pvc} is not Bound."
        echo "       Current state: ${phase}"
        exit 1
    fi

    echo "[PASS] PVC ${pvc}: Bound"
done

###############################################################################
# STEP 9
###############################################################################

echo
echo "[9/9] Publishing deployment state..."

mkdir -p "${RUNTIME_DIR}"

POD="$(get_pod)"

IMAGE_ID="$(
    kubectl get pod "${POD}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.status.containerStatuses[0].imageID}' \
        2>/dev/null || true
)"

cat > "${RUNTIME_DIR}/deployment.json" <<JSON
{
  "database": "sqlserver",
  "provider": "kubernetes",
  "edition": "${EDITION}",
  "namespace": "${NAMESPACE}",
  "deployment": "${DEPLOYMENT}",
  "service": "${SERVICE}",
  "port": 1433,
  "image": "${IMAGE}",
  "image_id": "${IMAGE_ID}",
  "storage": {
    "data": "sqlserver-data",
    "backup": "sqlserver-backup"
  },
  "status": "READY"
}
JSON

echo
echo "===== DEPLOYMENT ====="

kubectl get deployment \
    "${DEPLOYMENT}" \
    -n "${NAMESPACE}"

echo
echo "===== PODS ====="

kubectl get pods \
    -n "${NAMESPACE}"

echo
echo "===== SERVICE ====="

kubectl get service \
    "${SERVICE}" \
    -n "${NAMESPACE}"

echo
echo "===== PERSISTENT STORAGE ====="

kubectl get pvc \
    -n "${NAMESPACE}"

echo
echo "=================================================="
echo " SQL SERVER PLATFORM READY"
echo "=================================================="
echo
echo "Edition:"
echo "  ${SERVER_EDITION} (${SERVER_VERSION})"
echo
echo "Namespace:"
echo "  ${NAMESPACE}"
echo
echo "In-cluster endpoint:"
echo "  ${SERVICE}.${NAMESPACE}.svc.cluster.local:1433"
echo
echo "Storage:"
echo "  DATA PVC   -> sqlserver-data   (/var/opt/mssql)"
echo "  BACKUP PVC -> sqlserver-backup (/backup)"
echo
echo "Local access:"
echo "  kubectl port-forward -n ${NAMESPACE} svc/${SERVICE} 1433:1433"
echo
echo "Validation:"
echo "  ${SCRIPT_DIR}/validate.sh"
echo
echo "Deployment state:"
echo "  ${RUNTIME_DIR}/deployment.json"
echo
echo "Log:"
echo "  ${LOG_FILE}"
echo
echo "[PASS] SQL Server Kubernetes platform converged."
echo
