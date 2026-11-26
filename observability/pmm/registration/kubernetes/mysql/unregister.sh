#!/usr/bin/env bash
# dbplat-count-no-crd: a missing operator (no CRD) counts as 0 instead of a silent exit under pipefail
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
echo " UNREGISTER PXC SERVICE FROM PMM"
echo "=================================================="

###############################################################################
# Discover PXC
###############################################################################

# FIX: previously jumped straight to jsonpath '{.items[0]...}' with no
# check that any PXC cluster exists -- against an empty result set this
# throws a raw "array index out of bounds" jsonpath error instead of a
# clean message. Same guard as register_pxc_service.sh's own fix, but
# treated as a benign no-op (exit 0) rather than an error: unregister's
# purpose includes cleaning up a stale PMM registration left behind
# after the underlying cluster is already gone, so failing outright here
# would make it impossible to ever use unregister for that case. Matches
# the same reasoning applied to the Postgres/CNPG unregister fix.
PXC_COUNT="$(
    { kubectl get pxc -A --no-headers 2>/dev/null || true; } |
        wc -l |
        tr -d ' '
)"

if [[ "${PXC_COUNT}" == "0" ]]; then
    echo "[INFO] MySQL (PXC) cluster is not currently deployed."
    echo "[INFO] Nothing to unregister."
    exit 0
fi

if [[ "${PXC_COUNT}" != "1" ]]; then
    echo "[ERROR] Expected exactly one PXC cluster; found ${PXC_COUNT}"
    kubectl get pxc -A
    exit 1
fi

PXC_NAME="$(kubectl get pxc -A -o jsonpath='{.items[0].metadata.name}')"

MYSQL_SERVICE_NAME="${PXC_NAME}"

echo "[INFO] PXC cluster : ${PXC_NAME}"

###############################################################################
# PMM Pod
###############################################################################

echo
echo "[STEP 1] Discover PMM pod"

# FIX: this used to jump straight to jsonpath '{.items[0]...}' with no
# check that a PMM pod actually exists, throwing a raw "array index out
# of bounds" error instead of a clean message (same bug already fixed
# in register_pxc_service.sh). Treated as a benign no-op (exit 0) here
# rather than an error, matching this script's own established
# philosophy for the PXC-not-deployed case above: unregister's purpose
# includes cleaning up stale state, so "nothing to unregister from"
# should never be a hard failure.
PMM_POD_COUNT="$(
    kubectl get pods \
        -n "${PMM_NAMESPACE}" \
        -l app.kubernetes.io/component=pmm-server \
        --field-selector=status.phase=Running \
        --no-headers 2>/dev/null |
        wc -l |
        tr -d ' '
)"

if [[ "${PMM_POD_COUNT}" == "0" ]]; then
    echo "[INFO] PMM is not currently deployed."
    echo "[INFO] Nothing to unregister."
    exit 0
fi


# FIX: this used to jump straight to jsonpath '{.items[0]...}' with no
# check that a PMM pod actually exists, throwing a raw "array index out
# of bounds" error instead of a clean message (same bug already fixed
# in register_pxc_service.sh). Treated as a benign no-op (exit 0) here
# rather than an error, matching this script's own established
# philosophy for the PXC-not-deployed case above: unregister's purpose
# includes cleaning up stale state, so "nothing to unregister from"
# should never be a hard failure.
PMM_POD_COUNT="$(
    kubectl get pods \
        -n "${PMM_NAMESPACE}" \
        -l app.kubernetes.io/component=pmm-server \
        --field-selector=status.phase=Running \
        --no-headers 2>/dev/null |
        wc -l |
        tr -d ' '
)"

if [[ "${PMM_POD_COUNT}" == "0" ]]; then
    echo "[INFO] PMM is not currently deployed."
    echo "[INFO] Nothing to unregister."
    exit 0
fi


# FIX: this used to jump straight to jsonpath '{.items[0]...}' with no
# check that a PMM pod actually exists, throwing a raw "array index out
# of bounds" error instead of a clean message (same bug already fixed
# in register_pxc_service.sh). Treated as a benign no-op (exit 0) here
# rather than an error, matching this script's own established
# philosophy for the PXC-not-deployed case above: unregister's purpose
# includes cleaning up stale state, so "nothing to unregister from"
# should never be a hard failure.
PMM_POD_COUNT="$(
    kubectl get pods \
        -n "${PMM_NAMESPACE}" \
        -l app.kubernetes.io/component=pmm-server \
        --field-selector=status.phase=Running \
        --no-headers 2>/dev/null |
        wc -l |
        tr -d ' '
)"

if [[ "${PMM_POD_COUNT}" == "0" ]]; then
    echo "[INFO] PMM is not currently deployed."
    echo "[INFO] Nothing to unregister."
    exit 0
fi


# FIX: this used to jump straight to jsonpath '{.items[0]...}' with no
# check that a PMM pod actually exists, throwing a raw "array index out
# of bounds" error instead of a clean message (same bug already fixed
# in register_pxc_service.sh). Treated as a benign no-op (exit 0) here
# rather than an error, matching this script's own established
# philosophy for the PXC-not-deployed case above: unregister's purpose
# includes cleaning up stale state, so "nothing to unregister from"
# should never be a hard failure.
PMM_POD_COUNT="$(
    kubectl get pods \
        -n "${PMM_NAMESPACE}" \
        -l app.kubernetes.io/component=pmm-server \
        --field-selector=status.phase=Running \
        --no-headers 2>/dev/null |
        wc -l |
        tr -d ' '
)"

if [[ "${PMM_POD_COUNT}" == "0" ]]; then
    echo "[INFO] PMM is not currently deployed."
    echo "[INFO] Nothing to unregister."
    exit 0
fi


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

# Same fix as register_pxc_service.sh's STEP 2, same reason: pmm-0's
# bundled local agent isn't authenticated to its own PMM Server for
# privileged operations (remove included, not just add) the way Docker's
# separately-deployed pmm-client is via PMM_AGENT_SERVER_USERNAME/
# PASSWORD env vars at container start. Confirmed live for `add`; `remove`
# is the same underlying agent-to-server auth path, so it needs the same
# `pmm-admin config` call first.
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

# This step must be idempotent -- after the first successful run the
# node is already registered, so `pmm-admin config` fails with "Node
# with name pmm-0 already exists" on every subsequent run -- confirmed
# live. --force looked like the fix (it's what the tool's own error
# message suggests) but its actual behavior, per `pmm-admin config
# --help`, is "Remove Node with that name with all dependent Services
# and Agents if one exist" -- destructive, and this same pmm-0 node
# already has an unrelated postgres_exporter agent registered (confirmed
# live in register_pxc_service.sh's STEP 3 pmm-admin status output).
# --force would silently wipe that working registration every time this
# script runs. Instead: only treat the specific "already exists" case as
# success -- that's the intended steady state after the first run. Any
# OTHER config failure (e.g. a genuinely wrong password) still aborts
# the script loudly.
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
        # Benign, expected steady state -- don't print the scary raw
        # "Failed to register..." text for something that isn't actually
        # a failure.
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
echo "[STEP 3] Remove MySQL registration"

kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_POD}" -- \
    pmm-admin remove mysql --server-url="https://${PMM_ADMIN_USER}:${PMM_ADMIN_PASSWORD_ENC}@127.0.0.1:8443" --server-insecure-tls "${MYSQL_SERVICE_NAME}" \
    || true

# dbplat-pmm-inventory: clear whatever PMM still holds -- the same view as Registration status
bash "${ROOT_DIR}/observability/pmm/registration/kubernetes/inventory.sh" remove mysql

sleep 5

kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_POD}" -- \
    pmm-admin list

echo
echo "=================================================="
echo " PXC REGISTRATION REMOVED FROM PMM"
echo "=================================================="
echo
