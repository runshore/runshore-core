#!/usr/bin/env bash
# dbplat-pmm-current-password: pmm-admin add/remove pass the current admin password (--server-url)

set -Eeuo pipefail

###############################################################################
# Directories
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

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
#
# FIX: previously jumped straight to jsonpath '{.items[0]...}' with no
# check that any cluster actually exists -- against an empty result set
# this throws a raw "array index out of bounds" jsonpath error straight
# to the caller (and to the UI activity feed) instead of a clean message.
# Same class of guard already used by the MongoDB (PSMDB_COUNT) and
# MySQL (pxc count) registration scripts in this same directory tree --
# applying the identical pattern here for consistency.
source "${ROOT_DIR}/platform/lib/cnpg_main_cluster.sh"  # dbplat-cnpg-main-cluster: PITR clones are not counted
CNPG_MAIN="$(cnpg_main_clusters)"
CNPG_COUNT="$(grep -c . <<<"${CNPG_MAIN}" || true)"
CNPG_CLONES="$(cnpg_pitr_clones | awk '{print $2}' | paste -sd, - || true)"
[[ -n "${CNPG_CLONES}" ]] && echo "[INFO] Not counted (PITR clone): ${CNPG_CLONES}"

if [[ "${CNPG_COUNT}" == "0" ]]; then
    echo "[ERROR] PostgreSQL (CNPG) cluster is not currently deployed."
    exit 1
fi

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

# Was reading from "postgres-app-secret" (created by
# db-platform/postgres/deploy/kubernetes/create_postgresql_secret.sh),
# which is a plain Kubernetes secret manually created alongside the
# cluster manifest -- but confirmed live that CNPG's own bootstrap.initdb
# in the cluster manifest never references it (no explicit "secret:"
# field, just "owner: appuser"), so CNPG falls back to auto-generating
# its OWN separate secret for the appuser role with a real, randomly-
# generated password. Confirmed conclusively by reading
# observability/newrelic/deploy/kubernetes/deploy_postgres_telemetry.sh
# (already proven working, its own logs show the actual long random
# password in use): it reads from "<cluster-name>-app"
# (platform-postgres-app here) using username/password/dbname keys, not
# from postgres-app-secret at all. Matching that exact, proven source
# instead.
echo
echo "[STEP 1] Retrieve PostgreSQL credentials"

POSTGRES_APP_SECRET="${CLUSTER_NAME}-pmm"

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
# Check existing registration before proceeding
###############################################################################

echo
echo "[STEP 4] Check existing PMM registration"

EXISTING_SERVICES="$(
    kubectl exec \
        -n "${PMM_NAMESPACE}" \
        "${PMM_POD}" -- \
        pmm-admin list
)"

# Match the exact PostgreSQL service name in PMM's service inventory.
if printf '%s\\n' "${EXISTING_SERVICES}" |
    awk -v name="${SERVICE_NAME}" '
        $1 == "PostgreSQL" && $2 == name { found=1 }
        END { exit !found }
    '
then
    echo
    echo "=================================================="
    echo "[ALERT] PostgreSQL IS ALREADY REGISTERED IN PMM"
    echo "=================================================="
    echo "Service: ${SERVICE_NAME}"
    echo
    echo "No changes have been made."
    echo
    echo "Unregister it explicitly before registering again:"
    echo "  bash observability/pmm/registration/kubernetes/postgres/unregister_cnpg_service.sh"
    echo
    echo "After unregistering, rerun:"
    echo "  bash tools/register-postgres-pmm.sh"
    exit 2
fi

echo "[OK] No existing PostgreSQL registration found."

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
#
# FIX: a blank line previously sat between the --host and --port
# arguments. A line ending in a bare backslash continues onto the next
# physical line -- but that next line was empty, so the continuation
# joined nothing and the command silently terminated right after
# --host. Everything from --port onward was never actually passed to
# pmm-admin; bash would have gone on to try (and fail) to execute
# "--port=... --username=... ..." as its own bogus command. No blank
# lines are permitted inside a backslash-continued command.
kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_POD}" -- \
    pmm-admin add postgresql --server-url="https://${PMM_ADMIN_USER}:${PMM_ADMIN_PASSWORD_ENC}@127.0.0.1:8443" --server-insecure-tls \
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
