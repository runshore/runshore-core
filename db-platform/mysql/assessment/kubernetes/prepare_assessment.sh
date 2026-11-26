#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Directories
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

###############################################################################
# Environment
###############################################################################

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/mysql.env"

MYSQL_NAMESPACE="${MYSQL_NAMESPACE:-mysql}"
PXC_NAME="${PXC_NAME:-pxc-db}"

ASSESSMENT_DATABASE="${MYSQL_ASSESSMENT_DATABASE:-assessmentdb}"

ASSESSMENT_RUNTIME_ROOT="${RUNTIME_ROOT}/assessments/mysql/kubernetes"
ASSESSMENT_STATE_FILE="${ASSESSMENT_RUNTIME_ROOT}/assessment.env"

###############################################################################
# Helpers
###############################################################################

fail() {
    echo "[ERROR] $*" >&2
    exit 1
}

###############################################################################
# Banner
###############################################################################

echo
echo "=================================================="
echo " PREPARE MYSQL PXC PITR ASSESSMENT"
echo "=================================================="

###############################################################################
# STEP 1 — Validate prerequisites
###############################################################################

echo
echo "[STEP 1] Validate prerequisites"

for command_name in kubectl base64; do
    command -v "${command_name}" >/dev/null 2>&1 ||
        fail "Required command unavailable: ${command_name}"
done

kubectl get --raw='/readyz' \
    --request-timeout=10s \
    >/dev/null ||
    fail "Kubernetes API unavailable"

echo "[OK] Kubernetes API reachable"
echo "[OK] Required tooling available"

###############################################################################
# STEP 2 — Validate namespace
###############################################################################

echo
echo "[STEP 2] Validate MySQL namespace"

kubectl get namespace "${MYSQL_NAMESPACE}" >/dev/null 2>&1 ||
    fail "MySQL namespace unavailable: ${MYSQL_NAMESPACE}"

echo "[OK] Namespace available: ${MYSQL_NAMESPACE}"

###############################################################################
# STEP 3 — Validate PXC cluster
###############################################################################

echo
echo "[STEP 3] Validate PXC cluster"

kubectl get pxc \
    "${PXC_NAME}" \
    -n "${MYSQL_NAMESPACE}" \
    >/dev/null 2>&1 ||
    fail "PXC cluster unavailable: ${MYSQL_NAMESPACE}/${PXC_NAME}"

PXC_STATUS="$(
    kubectl get pxc \
        "${PXC_NAME}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.status.state}'
)"

PXC_READY="$(
    kubectl get pxc \
        "${PXC_NAME}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.status.pxc.ready}'
)"

PXC_SIZE="$(
    kubectl get pxc \
        "${PXC_NAME}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.spec.pxc.size}'
)"

[[ "${PXC_STATUS}" == "ready" ]] ||
    fail "PXC cluster is not ready. Current state: ${PXC_STATUS:-unknown}"

[[ -n "${PXC_READY}" ]] ||
    fail "Unable to determine number of ready PXC instances"

[[ -n "${PXC_SIZE}" ]] ||
    fail "Unable to determine configured PXC size"

[[ "${PXC_READY}" == "${PXC_SIZE}" ]] ||
    fail "PXC cluster is not fully ready: ${PXC_READY}/${PXC_SIZE}"

echo "[OK] PXC cluster ready"
echo "[INFO] Cluster : ${PXC_NAME}"
echo "[INFO] Ready   : ${PXC_READY}/${PXC_SIZE}"

###############################################################################
# STEP 4 — Validate PITR configuration
###############################################################################

echo
echo "[STEP 4] Validate PXC PITR configuration"

PITR_ENABLED="$(
    kubectl get pxc \
        "${PXC_NAME}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.spec.backup.pitr.enabled}'
)"

PITR_STORAGE="$(
    kubectl get pxc \
        "${PXC_NAME}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.spec.backup.pitr.storageName}'
)"

[[ "${PITR_ENABLED}" == "true" ]] ||
    fail "PXC PITR is not enabled"

[[ -n "${PITR_STORAGE}" ]] ||
    fail "PXC PITR storageName is not configured"

echo "[OK] PXC PITR enabled"
echo "[INFO] PITR storage : ${PITR_STORAGE}"

###############################################################################
# STEP 5 — Validate PITR storage
###############################################################################

echo
echo "[STEP 5] Validate PITR backup storage"

# BEGIN pitr-storage (one block for every scope: AWS S3, MinIO, Google Cloud
# Storage via its S3 endpoint, Azure Blob)
_pitr_storage_field() {
    kubectl get pxc "${PXC_NAME}" -n "${MYSQL_NAMESPACE}" \
        -o "jsonpath={.spec.backup.storages.${PITR_STORAGE}.$1}"
}

STORAGE_TYPE="$(_pitr_storage_field type)"

case "${STORAGE_TYPE}" in
    s3)
        STORAGE_BUCKET="$(_pitr_storage_field s3.bucket)"
        STORAGE_ENDPOINT="$(_pitr_storage_field s3.endpointUrl)"
        STORAGE_SECRET="$(_pitr_storage_field s3.credentialsSecret)"
        # AWS S3 has no endpointUrl (regional default); MinIO / GCS have one
        STORAGE_ENDPOINT="${STORAGE_ENDPOINT:-AWS S3 regional endpoint}"
        ;;
    azure)
        STORAGE_BUCKET="$(_pitr_storage_field azure.container)"
        STORAGE_ENDPOINT="$(_pitr_storage_field azure.endpointUrl)"
        STORAGE_SECRET="$(_pitr_storage_field azure.credentialsSecret)"
        STORAGE_ENDPOINT="${STORAGE_ENDPOINT:-Azure Blob}"
        ;;
    *)
        fail "Unsupported PITR storage type: ${STORAGE_TYPE:-unset} (expected s3 or azure)"
        ;;
esac

[[ -n "${STORAGE_BUCKET}" ]] ||
    fail "PITR ${STORAGE_TYPE} bucket/container unavailable"

[[ -n "${STORAGE_SECRET}" ]] ||
    fail "PITR credentials secret unavailable"
# END pitr-storage

kubectl get secret \
    "${STORAGE_SECRET}" \
    -n "${MYSQL_NAMESPACE}" \
    >/dev/null 2>&1 ||
    fail "PITR storage credential secret missing: ${STORAGE_SECRET}"

echo "[OK] PITR storage configuration valid"
echo "[INFO] Type     : ${STORAGE_TYPE}"
echo "[INFO] Bucket   : ${STORAGE_BUCKET} (bucket / container)"
echo "[INFO] Endpoint : ${STORAGE_ENDPOINT}"
echo "[INFO] Secret   : ${STORAGE_SECRET}"

###############################################################################
# STEP 6 — Validate PITR collector
###############################################################################

echo
echo "[STEP 6] Validate PITR collector"

PITR_POD="$(
    kubectl get pods \
        -n "${MYSQL_NAMESPACE}" \
        -l "app.kubernetes.io/component=pitr" \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

# Operator versions/labels can differ, so fall back to the known PXC PITR
# deployment naming convention if the component label does not resolve.
if [[ -z "${PITR_POD}" ]]; then
    PITR_POD="$(
        kubectl get pods \
            -n "${MYSQL_NAMESPACE}" \
            --field-selector=status.phase=Running \
            -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' |
        grep "^${PXC_NAME}-pitr-" |
        head -1 ||
        true
    )"
fi

[[ -n "${PITR_POD}" ]] ||
    fail "No running PITR collector pod discovered for ${PXC_NAME}"

echo "[OK] PITR collector running"
echo "[INFO] Pod : ${PITR_POD}"

###############################################################################
# STEP 7 — Discover PXC endpoint
###############################################################################

echo
echo "[STEP 7] Discover PXC HAProxy endpoint"

MYSQL_SERVICE="${PXC_NAME}-haproxy"

kubectl get service \
    "${MYSQL_SERVICE}" \
    -n "${MYSQL_NAMESPACE}" \
    >/dev/null 2>&1 ||
    fail "PXC HAProxy service unavailable: ${MYSQL_SERVICE}"

MYSQL_HOST="${MYSQL_SERVICE}.${MYSQL_NAMESPACE}.svc.cluster.local"
MYSQL_PORT="3306"

echo "[OK] MySQL endpoint discovered"
echo "[INFO] Host : ${MYSQL_HOST}"
echo "[INFO] Port : ${MYSQL_PORT}"

###############################################################################
# STEP 8 — Validate administrative credentials
###############################################################################

echo
echo "[STEP 8] Validate PXC administrative credentials"

PXC_SECRET="${PXC_NAME}-secrets"

kubectl get secret \
    "${PXC_SECRET}" \
    -n "${MYSQL_NAMESPACE}" \
    >/dev/null 2>&1 ||
    fail "PXC secret unavailable: ${PXC_SECRET}"

ROOT_PASSWORD="$(
    kubectl get secret \
        "${PXC_SECRET}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.data.root}' |
    base64 --decode
)"

[[ -n "${ROOT_PASSWORD}" ]] ||
    fail "PXC root password unavailable"

echo "[OK] PXC administrative credential available"

###############################################################################
# STEP 9 — Discover PXC pod and validate SQL access
###############################################################################

echo
echo "[STEP 9] Validate MySQL connectivity"

PXC_POD="$(
    kubectl get pods \
        -n "${MYSQL_NAMESPACE}" \
        -l app.kubernetes.io/component=pxc \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

[[ -n "${PXC_POD}" ]] ||
    fail "No running PXC pod discovered"

MYSQL_VERSION="$(
    kubectl exec \
        -n "${MYSQL_NAMESPACE}" \
        "${PXC_POD}" -- \
        env MYSQL_PWD="${ROOT_PASSWORD}" \
        mysql \
            -uroot \
            --protocol=socket \
            -Nse \
            'SELECT VERSION();'
)"

[[ -n "${MYSQL_VERSION}" ]] ||
    fail "Unable to connect to MySQL"

echo "[OK] MySQL administrative connection successful"
echo "[INFO] Pod     : ${PXC_POD}"
echo "[INFO] Version : ${MYSQL_VERSION}"

unset ROOT_PASSWORD

###############################################################################
# STEP 10 — Converge assessment runtime
###############################################################################

echo
echo "[STEP 10] Converge assessment runtime"

mkdir -p "${ASSESSMENT_RUNTIME_ROOT}"

cat > "${ASSESSMENT_STATE_FILE}" <<STATE
export MYSQL_NAMESPACE="${MYSQL_NAMESPACE}"
export PXC_NAME="${PXC_NAME}"
export PXC_SECRET="${PXC_SECRET}"

export MYSQL_SERVICE="${MYSQL_SERVICE}"
export MYSQL_HOST="${MYSQL_HOST}"
export MYSQL_PORT="${MYSQL_PORT}"

export MYSQL_ASSESSMENT_DATABASE="${ASSESSMENT_DATABASE}"

export PITR_STORAGE="${PITR_STORAGE}"
export PITR_STORAGE_TYPE="${STORAGE_TYPE}"
export PITR_BUCKET="${STORAGE_BUCKET}"
export PITR_ENDPOINT="${STORAGE_ENDPOINT}"
export PITR_CREDENTIAL_SECRET="${STORAGE_SECRET}"

export MYSQL_ASSESSMENT_RUNTIME="${ASSESSMENT_RUNTIME_ROOT}"
STATE

chmod 600 "${ASSESSMENT_STATE_FILE}"

echo "[OK] Assessment runtime prepared"
echo "[INFO] State : ${ASSESSMENT_STATE_FILE}"

###############################################################################
# Summary
###############################################################################

echo
echo "=================================================="
echo " MYSQL PXC PITR ASSESSMENT READY"
echo "=================================================="
echo
printf '%-24s %s\n' "Cluster" "${PXC_NAME}"
printf '%-24s %s\n' "Namespace" "${MYSQL_NAMESPACE}"
printf '%-24s %s\n' "PXC instances" "${PXC_READY}/${PXC_SIZE}"
printf '%-24s %s\n' "Database" "${ASSESSMENT_DATABASE}"
printf '%-24s %s\n' "MySQL endpoint" "${MYSQL_HOST}:${MYSQL_PORT}"
printf '%-24s %s\n' "PITR" "enabled"
printf '%-24s %s\n' "PITR collector" "${PITR_POD}"
printf '%-24s %s\n' "Backup storage" "${PITR_STORAGE}"
printf '%-24s %s\n' "Backup bucket" "${STORAGE_BUCKET}"
printf '%-24s %s\n' "Runtime state" "${ASSESSMENT_STATE_FILE}"
echo
