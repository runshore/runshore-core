#!/usr/bin/env bash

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
echo " REGISTER POSTGRESQL (CNPG) INTO PMM"
echo "=================================================="

###############################################################################
# Discover CNPG cluster
###############################################################################

# Live discovery, not hardcoded -- same convention already proven in the
# MySQL (kubectl get pxc -A) and MongoDB (kubectl get psmdb -A)
# registration scripts in this same directory tree. CNPG's own CR:
# confirmed live in db-platform/postgres/manifests/cnpg/cluster.yaml.tpl
# -- apiVersion postgresql.cnpg.io/v1, kind Cluster.
source "${ROOT_DIR}/platform/lib/cnpg_main_cluster.sh"  # dbplat-cnpg-main-cluster: PITR clones are not counted
CNPG_MAIN="$(cnpg_main_clusters)"
CNPG_COUNT="$(grep -c . <<<"${CNPG_MAIN}" || true)"
CNPG_CLONES="$(cnpg_pitr_clones | awk '{print $2}' | paste -sd, - || true)"
[[ -n "${CNPG_CLONES}" ]] && echo "[INFO] Not counted (PITR clone): ${CNPG_CLONES}"
if [[ "${CNPG_COUNT}" != "1" ]]; then
    echo "[ERROR] Expected exactly one CNPG cluster; found ${CNPG_COUNT} (PITR clones not counted)"
    kubectl get cluster.postgresql.cnpg.io -A
    exit 1
fi
POSTGRES_NAMESPACE="$(awk '{print $1}' <<<"${CNPG_MAIN}")"
CLUSTER_NAME="$(awk '{print $2}' <<<"${CNPG_MAIN}")"

# CNPG automatically creates <cluster-name>-rw/-ro/-r services -- -rw is
# the read-write primary endpoint, confirmed live in this same session's
# very first Postgres Kubernetes deploy output (platform-postgres-r,
# platform-postgres-ro, platform-postgres-rw services all present).
SERVICE_NAME="${CLUSTER_NAME}"
POSTGRES_HOST="${CLUSTER_NAME}-rw.${POSTGRES_NAMESPACE}.svc.cluster.local"
POSTGRES_PORT=5432

echo "[INFO] Postgres namespace : ${POSTGRES_NAMESPACE}"
echo "[INFO] Postgres cluster   : ${CLUSTER_NAME}"
echo "[INFO] Postgres host      : ${POSTGRES_HOST}"

###############################################################################
# Credentials
###############################################################################

# The app secret this cluster's own deploy pipeline creates -- confirmed
# live by reading db-platform/postgres/deploy/kubernetes/
# create_postgresql_secret.sh directly: plain "username"/"password"/
# "database" keys (a kubectl create secret generic, not CNPG's own
# auto-generated superuser secret format).
echo
echo "[STEP 1] Retrieve PostgreSQL credentials"

POSTGRES_APP_SECRET="${POSTGRES_APP_SECRET:-postgres-app-secret}"

POSTGRES_USER="$(
kubectl get secret "${POSTGRES_APP_SECRET}" \
    -n "${POSTGRES_NAMESPACE}" \
    -o jsonpath='{.data.username}' |
base64 --decode
)"

POSTGRES_PASSWORD="$(
kubectl get secret "${POSTGRES_APP_SECRET}" \
    -n "${POSTGRES_NAMESPACE}" \
    -o jsonpath='{.data.password}' |
base64 --decode
)"

POSTGRES_DATABASE="$(
kubectl get secret "${POSTGRES_APP_SECRET}" \
    -n "${POSTGRES_NAMESPACE}" \
    -o jsonpath='{.data.database}' |
base64 --decode
)"

echo "[OK] Credentials loaded"

###############################################################################
# PMM Pod
###############################################################################

echo
echo "[STEP 2] Discover PMM pod"

PMM_POD=""

for i in {1..30}; do
    PMM_POD="$(
    kubectl get pods \
        -n "${PMM_NAMESPACE}" \
        -l app.kubernetes.io/component=pmm-server \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
    )"

    [[ -n "${PMM_POD}" ]] && break

    sleep 5
done

[[ -n "${PMM_POD}" ]]

echo "[OK] ${PMM_POD}"

###############################################################################
# Authenticate local pmm-agent
###############################################################################

echo
echo "[STEP 3] Authenticate pmm-agent to PMM Server"

# Identical, proven pattern from register_pxc_service.sh (MySQL) --
# pmm-0's bundled local agent isn't authenticated to its own PMM Server
# for privileged operations by default; confirmed live there, applies
# identically here since this is PMM-side, not database-specific.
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

# --force intentionally NOT used here (see register_pxc_service.sh's own
# note on why): it deletes the whole Node and every dependent
# Service/Agent, not just this one. Only the specific "already exists"
# case is treated as success; any other config failure still aborts.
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
# Remove existing registration
###############################################################################

echo
echo "[STEP 4] Remove existing registration"

kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_POD}" -- \
    pmm-admin remove postgresql "${SERVICE_NAME}" >/dev/null 2>&1 || true

###############################################################################
# Register
###############################################################################

echo
echo "[STEP 5] Register PostgreSQL"

# --database is required -- confirmed live this session for the Docker
# equivalent of this script: without it, PMM connects to the default
# "postgres" database rather than the one pg_stat_statements is actually
# enabled in, and postgresql_pgstatements_agent sits permanently on
# AGENT_STATUS_WAITING ("sql: no rows in result set") even though
# postgres_exporter itself reaches Running fine. --service-name/--host/
# --port/--username/--password/--database are all confirmed real,
# working named flags for `pmm-admin add postgresql` (unlike `add
# mongodb`, which uses positional args instead -- confirmed by a
# separate investigation documented in this same directory tree's
# mongodb/kubernetes/register_mongodb_replicaset.sh).
kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_POD}" -- \
    pmm-admin add postgresql \
        --service-name="${SERVICE_NAME}" \
        --host="${POSTGRES_HOST}" \
        --port="${POSTGRES_PORT}" \
        --username="${POSTGRES_USER}" \
        --password="${POSTGRES_PASSWORD}" \
        --database="${POSTGRES_DATABASE}" \
        --query-source=pgstatements \
        --metrics-mode=push \
        --custom-labels="cluster=cnpg,engine=postgresql,k8s=true"

###############################################################################
# Verify
###############################################################################

echo
echo "[STEP 6] Verify registration"

sleep 15

kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_POD}" -- \
    pmm-admin list

echo
echo "[OK] PostgreSQL successfully registered into PMM"
