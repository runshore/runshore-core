#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# Source system environment parameter properties safely
PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
[ -f "${PLATFORM_ENV}" ] && source "${PLATFORM_ENV}"

# state.env (written by deploy_postgresql_platform.sh on a successful
# Kubernetes deploy) is the source of truth for which scope this
# actually is — same file every other script tonight defers to.
STATE_FILE="${ROOT_DIR}/db-platform/postgres/runtime/state.env"
DEPLOYMENT_TARGET="docker"
if [[ -f "${STATE_FILE}" ]]; then
    # shellcheck disable=SC1090
    source "${STATE_FILE}"
fi

if [[ "${DEPLOYMENT_TARGET}" == "kubernetes" ]]; then

    PG_NAMESPACE="${POSTGRES_NAMESPACE:-postgres}"
    PG_CLUSTER="${CNPG_CLUSTER_NAME:-platform-postgres}"

    PG_POD="$(
        kubectl get pods -n "${PG_NAMESPACE}" \
            -l cnpg.io/cluster="${PG_CLUSTER}" \
            --field-selector=status.phase=Running \
            -o jsonpath='{.items[0].metadata.name}' \
            2>/dev/null || true
    )"

    if [[ -z "${PG_POD}" ]]; then
        echo "[ERROR] No running Postgres pods found in namespace ${PG_NAMESPACE} for cluster ${PG_CLUSTER}" >&2
        exit 1
    fi

    # Real credentials, fetched live from the CNPG-generated app secret —
    # NOT the Docker-oriented "postgres"/"postgres" fallback below, which
    # only matches the Docker container's actual superuser password, not
    # anything CNPG generates. This is the exact same secret + fields
    # already used successfully by the New Relic telemetry script and the
    # Connection Info panel tonight — state.env already recorded the
    # secret name and key names for exactly this purpose, just never
    # consumed here before now.
    PG_SECRET="${POSTGRES_SECRET_NAME:-${PG_CLUSTER}-app}"
    PG_USER_KEY="${POSTGRES_SECRET_USERNAME_KEY:-username}"
    PG_PASS_KEY="${POSTGRES_SECRET_PASSWORD_KEY:-password}"

    PGUSER="$(
        kubectl get secret "${PG_SECRET}" -n "${PG_NAMESPACE}" \
            -o jsonpath="{.data.${PG_USER_KEY}}" 2>/dev/null | base64 -d
    )"
    export PGPASSWORD="$(
        kubectl get secret "${PG_SECRET}" -n "${PG_NAMESPACE}" \
            -o jsonpath="{.data.${PG_PASS_KEY}}" 2>/dev/null | base64 -d
    )"
    PGDB="$(
        kubectl get secret "${PG_SECRET}" -n "${PG_NAMESPACE}" \
            -o jsonpath='{.data.dbname}' 2>/dev/null | base64 -d
    )"
    PGDB="${PGDB:-appdb}"
    PGPORT="5432"
    PSQL_HOST="${PG_CLUSTER}-rw"

    if [[ -z "${PGUSER}" || -z "${PGPASSWORD}" ]]; then
        echo "[ERROR] Could not read credentials from secret ${PG_SECRET} in namespace ${PG_NAMESPACE}" >&2
        exit 1
    fi

    run_psql() {
        kubectl exec -n "${PG_NAMESPACE}" "${PG_POD}" -- \
            env "PGPASSWORD=${PGPASSWORD}" psql -h "${PSQL_HOST}" -p "${PGPORT}" -U "${PGUSER}" -d "${PGDB}" "$@"
    }

    run_pgbench() {
        kubectl exec -n "${PG_NAMESPACE}" "${PG_POD}" -- \
            env "PGPASSWORD=${PGPASSWORD}" pgbench -h "${PSQL_HOST}" -p "${PGPORT}" -U "${PGUSER}" -d "${PGDB}" "$@"
    }

else

    # Unchanged from the original, proven Docker path.
    export PGPASSWORD="${POSTGRES_PASSWORD:-postgres}"
    PGPORT="${POSTGRES_PORT:-5432}"
    PGUSER="${POSTGRES_USER:-postgres}"
    PGDB="${POSTGRES_DATABASE:-assessmentdb}"
    PGHOST="${POSTGRES_HOST:-postgres-assessment}"
    PSQL_HOST="localhost"

    run_psql() {
        docker exec -e "PGPASSWORD=${PGPASSWORD}" -i "${PGHOST}" \
            psql -h "${PSQL_HOST}" -U "${PGUSER}" -d "${PGDB}" "$@"
    }

    run_pgbench() {
        docker exec -e "PGPASSWORD=${PGPASSWORD}" -i "${PGHOST}" \
            pgbench -h "${PSQL_HOST}" -U "${PGUSER}" -d "${PGDB}" "$@"
    }

fi

echo "==> [WORKLOAD] Target: postgres://${PGUSER}@${PSQL_HOST}:${PGPORT}/${PGDB} (${DEPLOYMENT_TARGET})"

# Step 1: Idempotent initialization of standard pgbench transaction schemas
if ! run_psql -c "SELECT 'pgbench_accounts'::regclass;" >/dev/null 2>&1; then
    echo "  [INFO] Initializing pgbench benchmark dataset scaling factor maps..."
    run_pgbench -i -s 10 >/dev/null
fi

# Step 2: Continuous stress simulation loop iteration engine
echo "  [LAUNCH] Initiating parallel multi-threaded load execution threads..."
while true; do
    run_pgbench -c 4 -j 2 -T 10 -P 2 > /tmp/pgbench_burst.log 2>&1 || true
    if [ -f "${SCRIPT_DIR}/run_stress2sql.sh" ]; then
        bash "${SCRIPT_DIR}/run_stress2sql.sh" >/dev/null 2>&1 || true
    fi
    sleep 1
done
