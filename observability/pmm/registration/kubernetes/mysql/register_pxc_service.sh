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
echo " REGISTER PXC SERVICE INTO PMM"
echo "=================================================="

###############################################################################
# Discover PXC
###############################################################################

# FIX: previously jumped straight to jsonpath '{.items[0]...}' with no
# check that any PXC cluster actually exists -- against an empty result
# set this throws a raw "array index out of bounds" jsonpath error
# straight to the caller instead of a clean message. Same guard pattern
# already applied to register_cnpg_service.sh (Postgres) and
# register_mongodb_replicaset.sh's own PSMDB_COUNT check.
PXC_COUNT="$(
    { kubectl get pxc -A --no-headers 2>/dev/null || true; } |
        wc -l |
        tr -d ' '
)"

if [[ "${PXC_COUNT}" == "0" ]]; then
    echo "[ERROR] MySQL (PXC) cluster is not currently deployed."
    exit 1
fi

if [[ "${PXC_COUNT}" != "1" ]]; then
    echo "[ERROR] Expected exactly one PXC cluster; found ${PXC_COUNT}"
    kubectl get pxc -A
    exit 1
fi

PXC_NAMESPACE="$(kubectl get pxc -A -o jsonpath='{.items[0].metadata.namespace}')"
PXC_NAME="$(kubectl get pxc -A -o jsonpath='{.items[0].metadata.name}')"

HAPROXY_SERVICE="$(
kubectl get svc \
    -n "${PXC_NAMESPACE}" \
    -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' |
grep -- '-haproxy$'
)"

MYSQL_HOST="${HAPROXY_SERVICE}.${PXC_NAMESPACE}.svc.cluster.local"
MYSQL_PORT="3306"

SERVICE_NAME="${PXC_NAME}"
CLUSTER_NAME="${PXC_NAME}"

echo "[INFO] PXC namespace : ${PXC_NAMESPACE}"
echo "[INFO] PXC cluster   : ${PXC_NAME}"
echo "[INFO] HAProxy svc   : ${HAPROXY_SERVICE}"

###############################################################################
# PMM Pod
###############################################################################

echo
echo "[STEP 1] Discover PMM pod"

# FIX: same class of bug as the PXC_COUNT guard above -- this used to
# jump straight to jsonpath '{.items[0]...}' with no check that a PMM
# pod actually exists. Against an empty result set that throws a raw
# "array index out of bounds" jsonpath error straight to the caller
# instead of a clean message. Confirmed live: this fires whenever PMM
# hasn't been (re)deployed yet in the current environment, e.g. after a
# full cluster rebuild that only redeployed MySQL/PXC.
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
    echo "[ERROR] PMM is not currently deployed (no running pmm-server pod found in namespace '${PMM_NAMESPACE}')."
    echo "[ERROR] Deploy PMM before registering MySQL into it."
    exit 1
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

# Confirmed root cause of "Unauthorized. Please check username and
# password." on `pmm-admin add`: this had nothing to do with MySQL
# credentials -- verified live with BOTH root (correct password, root@%
# unrestricted) and monitor (grants confirmed to already include PROCESS,
# REPLICATION CLIENT, SELECT on performance_schema.*), both rejected
# identically. The real cause: pmm-0 is the PMM SERVER pod's own bundled
# local agent. Docker's PMM client (registration/client/deploy.sh)
# authenticates explicitly via PMM_AGENT_SERVER_USERNAME/PASSWORD env
# vars at container start; the Helm-deployed server pod's bundled agent
# never gets that -- read-only ops like `pmm-admin status` work over
# local trust, but the privileged `add` operation doesn't. Confirmed
# live: `pmm-admin config --server-url=https://admin:<pw>@127.0.0.1:8443`
# against the running agent fixes it immediately, no pod restart needed.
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

# The password can contain characters (":", "`", etc.) that break
# user:pass@host URL syntax unencoded -- confirmed live. urlencode above
# percent-encodes it first.
PMM_ADMIN_PASSWORD_ENC="$(urlencode "${PMM_ADMIN_PASSWORD_RAW}")"

# This step must be idempotent -- REGISTER/UNREGISTER run it every time,
# and after the first successful run the node is already registered, so
# `pmm-admin config` fails with "Node with name pmm-0 already exists" on
# every subsequent run -- confirmed live. --force looked like the fix
# (it's what the tool's own error message suggests) but its actual
# behavior, per `pmm-admin config --help`, is "Remove Node with that name
# with all dependent Services and Agents if one exist" -- destructive,
# and this same pmm-0 node already has an unrelated postgres_exporter
# agent registered (confirmed live in STEP 3's pmm-admin status output).
# --force would silently wipe that working registration every time this
# script runs for MySQL. Instead: only treat the specific "already
# exists" case as success: that's not a real failure, it's the intended
# steady state after the first run. Any OTHER config failure (e.g. a
# genuinely wrong password) still aborts the script loudly.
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
# Credentials
###############################################################################

echo
echo "[STEP 3] Retrieve MySQL credentials"

# Was pulling the "root" secret key and registering pmm-admin as root.
# Confirmed live that this genuinely fails PMM's own auth check even with
# the objectively correct root password and root granted at the MySQL
# level with no host restriction (root@% exists) -- ruling out password
# and grants-on-root as the cause (the real cause was STEP 2, above).
# Percona's Operator provisions a dedicated "monitor" user specifically
# for this (visible in the pxc pod spec: MONITOR_PASSWORD from this same
# secret, MONITOR_HOST=%), and its grants were confirmed live to already
# cover exactly what's needed (PROCESS, REPLICATION CLIENT, SELECT on
# performance_schema.* -- the same three privileges
# observability/newrelic/registration/mysql/docker/register.sh grants its
# own monitoring user) plus more. Switching to it matches the Operator's
# intended design instead of reusing root.
MYSQL_MONITOR_USER="monitor"

MYSQL_PASSWORD="$(
kubectl get secret \
    "internal-${PXC_NAME}" \
    -n "${PXC_NAMESPACE}" \
    -o jsonpath='{.data.monitor}' |
base64 --decode
)"

echo "[OK] Credentials loaded"

###############################################################################
# PMM Status
###############################################################################

echo
echo "[STEP 4] Validate PMM"

kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_POD}" -- \
    pmm-admin status

###############################################################################
# Remove existing registration
###############################################################################

echo
echo "[STEP 5] Remove existing registration"

kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_POD}" -- \
    pmm-admin remove mysql --server-url="https://${PMM_ADMIN_USER}:${PMM_ADMIN_PASSWORD_ENC}@127.0.0.1:8443" --server-insecure-tls "${SERVICE_NAME}" >/dev/null 2>&1 || true

###############################################################################
# Register
###############################################################################

echo
echo "[STEP 6] Register MySQL"

kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_POD}" -- \
    pmm-admin add mysql --server-url="https://${PMM_ADMIN_USER}:${PMM_ADMIN_PASSWORD_ENC}@127.0.0.1:8443" --server-insecure-tls \
        --service-name="${SERVICE_NAME}" \
        --host="${MYSQL_HOST}" \
        --port="${MYSQL_PORT}" \
        --username="${MYSQL_MONITOR_USER}" \
        --password="${MYSQL_PASSWORD}" \
        --cluster="${CLUSTER_NAME}" \
        --query-source=perfschema \
        --metrics-mode=push \
        --comments-parsing=on \
        --disable-tablestats-limit=5000 \
        --max-query-length=4096 \
        --custom-labels="cluster=pxc,engine=percona,k8s=true"

###############################################################################
# Verify
###############################################################################

echo
echo "[STEP 7] Verify registration"

sleep 10

kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_POD}" -- \
    pmm-admin list

echo
echo "[OK] PXC successfully registered into PMM"
