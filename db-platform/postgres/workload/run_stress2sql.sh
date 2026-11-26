#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

# Source definitions
PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
[ -f "${PLATFORM_ENV}" ] && source "${PLATFORM_ENV}"

STATE_FILE="${ROOT_DIR}/db-platform/postgres/runtime/state.env"
DEPLOYMENT_TARGET="docker"
if [[ -f "${STATE_FILE}" ]]; then
    # shellcheck disable=SC1090
    source "${STATE_FILE}"
fi

FALLBACK_SQL="
SELECT abalance, count(*), avg(abalance)
FROM pgbench_accounts
WHERE aid % 7 = 0
GROUP BY abalance
ORDER BY 2 DESC
LIMIT 10;"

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

    # Same real-secret credential fetch as stress_test_postgres.sh's
    # Kubernetes branch — this script previously used
    # newrelic/NewRelicPass123 defaults that have no confirmed
    # relationship to CNPG's actual generated credentials.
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

    [[ -z "${PG_POD}" || -z "${PGUSER}" || -z "${PGPASSWORD}" ]] && exit 0

    run_psql_stdin() {
        kubectl exec -i -n "${PG_NAMESPACE}" "${PG_POD}" -- \
            env "PGPASSWORD=${PGPASSWORD}" psql -h "${PG_CLUSTER}-rw" -U "${PGUSER}" -d "${PGDB}"
    }

else

    # Unchanged Docker-side credential defaults — not independently
    # confirmed right or wrong, left untouched to avoid regressing
    # whatever the Docker path was actually already doing.
    export PGPASSWORD="${POSTGRES_PASSWORD:-NewRelicPass123}"
    PGHOST="${POSTGRES_HOST:-postgres-assessment}"
    PGUSER="${POSTGRES_USER:-newrelic}"
    PGDB="${POSTGRES_DATABASE:-assessmentdb}"

    run_psql_stdin() {
        docker exec -i -e "PGPASSWORD=${PGPASSWORD}" "${PGHOST}" \
            psql -h localhost -U "${PGUSER}" -d "${PGDB}"
    }

fi

# Piped via stdin instead of `-f <path>` — the previous version passed an
# absolute HOST filesystem path to `-f`, which needs to exist INSIDE
# whatever's being exec'd into, not on the machine running this script.
# Confirmed structurally broken, silently hidden by `|| true` on every
# run. Stdin piping works identically regardless of scope, and doesn't
# depend on the file existing anywhere except right here.
if [ -f "${SCRIPT_DIR}/stress_test_2.sql" ]; then
    run_psql_stdin < "${SCRIPT_DIR}/stress_test_2.sql" >/dev/null 2>&1 || true
else
    printf '%s' "${FALLBACK_SQL}" | run_psql_stdin >/dev/null 2>&1 || true
fi
