#!/usr/bin/env bash
# dbplat-pmm-current-password: pmm-admin add/remove pass the current admin password (--server-url)

set -Eeuo pipefail

###############################################################################
# Directories
###############################################################################

export SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"
export OBSERVABILITY_ROOT="${ROOT_DIR}/observability"
LOG_ROOT="${ROOT_DIR}/shared/logs"

cd "${ROOT_DIR}"
export OBSERVABILITY_ROOT
export LOG_ROOT

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/pmm.env"


###############################################################################
# Environment
###############################################################################

# platform.env must be loaded first because pmm.env consumes variables
# defined by the repository-wide environment contract, including
# OBSERVABILITY_ROOT and LOG_ROOT.
source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/pmm.env"

###############################################################################
# Banner
###############################################################################

echo
echo "=================================================="
echo " UNREGISTER MONGODB REPLICA SET FROM PMM"
echo "=================================================="

###############################################################################
# Discover MongoDB
###############################################################################

echo
echo "[STEP 1] Discover MongoDB cluster"

MONGODB_CLUSTER="$(
    kubectl get psmdb -A \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

if [[ -z "${MONGODB_CLUSTER}" ]]; then
    echo "[INFO] No PSMDB cluster discovered"
    echo "[INFO] Nothing to unregister"
    exit 0
fi

MONGODB_NAMESPACE="$(
    kubectl get psmdb -A \
        -o jsonpath='{.items[0].metadata.namespace}' \
        2>/dev/null || true
)"

SERVICE_NAME="${MONGODB_CLUSTER}"

echo "[INFO] MongoDB namespace : ${MONGODB_NAMESPACE}"
echo "[INFO] MongoDB cluster   : ${MONGODB_CLUSTER}"
echo "[INFO] PMM service name  : ${SERVICE_NAME}"

###############################################################################
# PMM Pod
###############################################################################

echo
echo "[STEP 2] Discover PMM pod"

PMM_POD="$(
    kubectl get pods \
        -n "${PMM_NAMESPACE}" \
        -l app.kubernetes.io/component=pmm-server \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

if [[ -z "${PMM_POD}" ]]; then
    echo "[ERROR] No running PMM server pod found in namespace ${PMM_NAMESPACE}"
    exit 1
fi

echo "[OK] ${PMM_POD}"

###############################################################################
# Authenticate local pmm-agent
###############################################################################

echo
echo "[STEP 3] Authenticate pmm-agent to PMM Server"

urlencode() {
    local string="${1}"
    local strlen=${#string}
    local encoded=""
    local pos c o

    for (( pos=0 ; pos<strlen ; pos++ )); do
        c="${string:$pos:1}"

        case "${c}" in
            [-_.~a-zA-Z0-9])
                o="${c}"
                ;;
            *)
                printf -v o '%%%02X' "'${c}"
                ;;
        esac

        encoded+="${o}"
    done

    printf '%s' "${encoded}"
}

PMM_ADMIN_PASSWORD_RAW="$(
    kubectl get secret \
        pmm-secret \
        -n "${PMM_NAMESPACE}" \
        -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' |
    base64 --decode
)"

if [[ -z "${PMM_ADMIN_PASSWORD_RAW}" ]]; then
    echo "[ERROR] Unable to retrieve PMM administrator password"
    exit 1
fi

PMM_ADMIN_PASSWORD_ENC="$(urlencode "${PMM_ADMIN_PASSWORD_RAW}")"

CONFIG_OUTPUT="$(
    kubectl exec \
        -n "${PMM_NAMESPACE}" \
        "${PMM_POD}" -- \
        pmm-admin config \
            --server-url="https://${PMM_ADMIN_USER}:${PMM_ADMIN_PASSWORD_ENC}@127.0.0.1:8443" \
            --server-insecure-tls \
        2>&1
)" && CONFIG_STATUS=0 || CONFIG_STATUS=$?

if [[ "${CONFIG_STATUS}" -ne 0 ]]; then
    if echo "${CONFIG_OUTPUT}" | grep -q "already exists"; then
        echo "[INFO] pmm-agent already registered with PMM Server -- continuing"
    else
        echo "${CONFIG_OUTPUT}"
        exit "${CONFIG_STATUS}"
    fi
else
    echo "${CONFIG_OUTPUT}"
fi

###############################################################################
# Validate current PMM state
###############################################################################

echo
echo "[STEP 4] Check MongoDB registration"

PMM_LIST="$(
    kubectl exec \
        -n "${PMM_NAMESPACE}" \
        "${PMM_POD}" -- \
        pmm-admin inventory list services \
        2>&1
)"

if ! echo "${PMM_LIST}" | grep -w "${SERVICE_NAME}" >/dev/null 2>&1; then
    echo "[INFO] MongoDB service ${SERVICE_NAME} is already absent from PMM"
    echo
    echo "=================================================="
    echo " MONGODB REGISTRATION ALREADY ABSENT"
    echo "=================================================="
    echo
    exit 0
fi

echo "[INFO] MongoDB service found: ${SERVICE_NAME}"

###############################################################################
# Unregister
###############################################################################

echo
echo "[STEP 5] Remove MongoDB registration"

kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_POD}" -- \
    pmm-admin remove mongodb --server-url="https://${PMM_ADMIN_USER}:${PMM_ADMIN_PASSWORD_ENC}@127.0.0.1:8443" --server-insecure-tls "${SERVICE_NAME}" || true

# dbplat-pmm-inventory: clear whatever PMM still holds -- the same view as Registration status
bash "${ROOT_DIR}/observability/pmm/registration/kubernetes/inventory.sh" remove mongodb

###############################################################################
# Validate removal
###############################################################################

echo
echo "[STEP 6] Validate MongoDB registration removal"

sleep 5

PMM_LIST="$(
    kubectl exec \
        -n "${PMM_NAMESPACE}" \
        "${PMM_POD}" -- \
        pmm-admin inventory list services \
        2>&1
)"

echo "${PMM_LIST}"

if echo "${PMM_LIST}" | grep -w "${SERVICE_NAME}" >/dev/null 2>&1; then
    echo
    echo "[ERROR] MongoDB service still exists in PMM: ${SERVICE_NAME}"
    exit 1
fi

echo
echo "[OK] MongoDB service absent from PMM: ${SERVICE_NAME}"

echo
echo "=================================================="
echo " MONGODB REGISTRATION REMOVED FROM PMM"
echo "=================================================="
echo
