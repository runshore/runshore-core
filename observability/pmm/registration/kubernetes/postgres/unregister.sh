#!/usr/bin/env bash
# dbplat-pmm-current-password: pmm-admin add/remove pass the current admin password (--server-url)
set -Eeuo pipefail
###############################################################################
# Directories
###############################################################################
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"
###############################################################################
# Environment
###############################################################################
source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/pmm.env"
###############################################################################
# Banner
###############################################################################
echo
echo "=================================================="
echo " UNREGISTER POSTGRESQL (CNPG) FROM PMM"
echo "=================================================="
###############################################################################
# Discover CNPG cluster
###############################################################################
# FIX: previously jumped straight to jsonpath '{.items[0]...}' with no
# check that any cluster exists -- against an empty result set this
# throws a raw "array index out of bounds" jsonpath error instead of a
# clean message. Same guard pattern as register_cnpg_service.sh's own
# fix, but treated as a benign no-op (exit 0) rather than an error:
# unregister's purpose includes cleaning up a stale PMM registration
# left behind after the underlying cluster is already gone, so failing
# outright here would make it impossible to ever use unregister for
# that case. If this assumption is wrong for how the UI expects this
# script to behave, this exit code is the first thing to revisit.
source "${ROOT_DIR}/platform/lib/cnpg_main_cluster.sh"  # dbplat-cnpg-main-cluster: PITR clones are not counted
CNPG_MAIN="$(cnpg_main_clusters)"
CNPG_COUNT="$(grep -c . <<<"${CNPG_MAIN}" || true)"
CNPG_CLONES="$(cnpg_pitr_clones | awk '{print $2}' | paste -sd, - || true)"
[[ -n "${CNPG_CLONES}" ]] && echo "[INFO] Not counted (PITR clone): ${CNPG_CLONES}"

if [[ "${CNPG_COUNT}" == "0" ]]; then
    echo "[INFO] PostgreSQL (CNPG) cluster is not currently deployed."
    echo "[INFO] Nothing to unregister."
    exit 0
fi

if [[ "${CNPG_COUNT}" != "1" ]]; then
    echo "[ERROR] Expected exactly one CNPG cluster; found ${CNPG_COUNT} (PITR clones not counted)"
    kubectl get cluster.postgresql.cnpg.io -A
    exit 1
fi

CLUSTER_NAME="$(awk '{print $2}' <<<"${CNPG_MAIN}")"
SERVICE_NAME="${CLUSTER_NAME}"
echo "[INFO] Postgres cluster : ${CLUSTER_NAME}"
###############################################################################
# PMM Pod
###############################################################################
echo
echo "[STEP 1] Discover PMM pod"
PMM_POD="$(
kubectl get pods \
    -n "${PMM_NAMESPACE}" \
    -l app.kubernetes.io/component=pmm-server \
    --field-selector=status.phase=Running \
    -o jsonpath='{.items[0].metadata.name}'
)"
[[ -n "${PMM_POD}" ]]
echo "[OK] ${PMM_POD}"
###############################################################################
# Authenticate local pmm-agent
###############################################################################
echo
echo "[STEP 2] Authenticate pmm-agent to PMM Server"
urlencode() {
    local string="${1}"
    local strlen=${#string}
    local encoded=""
    local pos c o
    for (( pos=0 ; pos<strlen ; pos++ )); do
        c="${string:$pos:1}"
        case "${c}" in
            [-_.~a-zA-Z0-9]) o="${c}" ;;
            *) printf -v o '%%%02X' "'${c}" ;;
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
# Unregister
###############################################################################
echo
echo "[STEP 3] Remove PostgreSQL registration"
kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_POD}" -- \
    pmm-admin remove postgresql --server-url="https://${PMM_ADMIN_USER}:${PMM_ADMIN_PASSWORD_ENC}@127.0.0.1:8443" --server-insecure-tls "${SERVICE_NAME}" \
    || true

# dbplat-pmm-inventory: clear whatever PMM still holds -- the same view as Registration status
bash "${ROOT_DIR}/observability/pmm/registration/kubernetes/inventory.sh" remove postgres
sleep 5
kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_POD}" -- \
    pmm-admin list
echo
echo "=================================================="
echo " POSTGRESQL REGISTRATION REMOVED FROM PMM"
echo "=================================================="
echo
