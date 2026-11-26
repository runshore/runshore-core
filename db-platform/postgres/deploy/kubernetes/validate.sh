#!/usr/bin/env bash
set -Eeuo pipefail

###############################################################################
#
# PostgreSQL Kubernetes Platform Validator
#
# Validation contract:
#
#   1. Prerequisites
#   2. CloudNativePG Operator
#   3. PostgreSQL Cluster
#   4. Pods
#   5. Services
#   6. Storage
#   7. Secrets
#   8. Connectivity
#   9. Monitoring User
#  10. Final platform validation
#
# Properties:
#   - Read-only.
#   - Idempotent.
#   - Deterministic.
#   - No infrastructure modification.
#   - No PostgreSQL role/password/configuration modification.
#   - Scope resolved by shared/env/resolve_scope.sh.
#   - Backup credential reference discovered from the live CNPG Cluster.
#   - Monitoring role discovered from canonical shared/env/postgres.env.
#
###############################################################################

###############################################################################
# Repository paths
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1
    pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." >/dev/null 2>&1
    pwd
)"

# dbplat-disk-check: VALIDATE fails if a Kubernetes node disk is almost full
source "${ROOT_DIR}/platform/lib/k8s_disk_check.sh"
dbplat_check_node_disk || { echo "[FAIL] Kubernetes node disk almost full -- see above"; exit 1; }

cd "${ROOT_DIR}"

###############################################################################
# Canonical PostgreSQL configuration
###############################################################################

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"

###############################################################################
# Canonical scope resolution
#
# Do not default SCOPE. resolve_scope.sh deliberately requires an explicit
# scope so validation cannot silently target the wrong Kubernetes cluster.
###############################################################################

if [[ -z "${SCOPE:-}" ]]; then
    printf "[FAIL] Kubernetes infrastructure failure: SCOPE is not set\n"
    exit 1
fi

source "${ROOT_DIR}/shared/env/resolve_scope.sh"

###############################################################################
# Validate canonical PostgreSQL configuration
###############################################################################

[[ -n "${POSTGRES_NAMESPACE:-}" ]] || {
    printf "[FAIL] PostgreSQL configuration failure: POSTGRES_NAMESPACE is undefined\n"
    exit 1
}

[[ -n "${POSTGRES_CLUSTER_NAME:-}" ]] || {
    printf "[FAIL] PostgreSQL configuration failure: POSTGRES_CLUSTER_NAME is undefined\n"
    exit 1
}

[[ -n "${POSTGRES_DATABASE:-}" ]] || {
    printf "[FAIL] PostgreSQL configuration failure: POSTGRES_DATABASE is undefined\n"
    exit 1
}

[[ -n "${POSTGRES_MONITOR_USER:-}" ]] || {
    printf "[FAIL] Monitoring configuration failure: POSTGRES_MONITOR_USER is undefined\n"
    exit 1
}

[[ -n "${POSTGRES_APP_SECRET:-}" ]] || {
    printf "[FAIL] PostgreSQL configuration failure: POSTGRES_APP_SECRET is undefined\n"
    exit 1
}

###############################################################################
# Kubernetes context
###############################################################################

KUBECTL_CONTEXT_ARGS=()

if [[ -n "${KUBE_CONTEXT:-}" ]]; then
    KUBECTL_CONTEXT_ARGS=(
        --context
        "${KUBE_CONTEXT}"
    )
fi

###############################################################################
# Output helpers
###############################################################################

pass() {
    printf "[PASS] %s\n" "$1"
}

info() {
    printf "[INFO] %s\n" "$1"
}

fail() {
    printf "[FAIL] %s\n" "$1"
    exit 1
}

###############################################################################
# Runtime values
###############################################################################

PRIMARY_POD=""
PSQL_CONTAINER=""

APP_USERNAME=""
APP_PASSWORD=""

BACKUP_SECRET_NAME=""
BACKUP_SECRET_KEYS=()

###############################################################################
# Kubernetes wrapper
#
# Every Kubernetes operation is explicitly bound to the resolved scope.
###############################################################################

kube() {
    kubectl "${KUBECTL_CONTEXT_ARGS[@]}" "$@"
}

###############################################################################
# Discover CNPG primary
#
# Primary source:
#   .status.currentPrimary
#
# Deterministic fallback:
#   cnpg.io/cluster=<cluster>
#   cnpg.io/instanceRole=primary
#
# Exactly one primary must resolve.
###############################################################################

discover_primary() {
    local current_primary
    local role
    local candidates
    local count

    current_primary="$(
        kube get cluster.postgresql.cnpg.io \
            "${POSTGRES_CLUSTER_NAME}" \
            -n "${POSTGRES_NAMESPACE}" \
            -o jsonpath='{.status.currentPrimary}' \
            2>/dev/null || true
    )"

    if [[ -n "${current_primary}" ]]; then

        role="$(
            kube get pod \
                "${current_primary}" \
                -n "${POSTGRES_NAMESPACE}" \
                -o jsonpath='{.metadata.labels.cnpg\.io/instanceRole}' \
                2>/dev/null || true
        )"

        [[ "${role}" == "primary" ]] || {
            fail "Kubernetes infrastructure failure: CNPG currentPrimary '${current_primary}' does not have instanceRole=primary"
        }

        PRIMARY_POD="${current_primary}"
        return 0
    fi

    candidates="$(
        kube get pods \
            -n "${POSTGRES_NAMESPACE}" \
            -l "cnpg.io/cluster=${POSTGRES_CLUSTER_NAME},cnpg.io/instanceRole=primary" \
            -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' \
            2>/dev/null || true
    )"

    count="$(
        printf '%s\n' "${candidates}" |
            awk 'NF {count++} END {print count+0}'
    )"

    [[ "${count}" -eq 1 ]] || {
        fail "Kubernetes infrastructure failure: expected exactly one CNPG primary, found ${count}"
    }

    PRIMARY_POD="$(
        printf '%s\n' "${candidates}" |
            awk 'NF {print; exit}'
    )"

    [[ -n "${PRIMARY_POD}" ]] || {
        fail "Kubernetes infrastructure failure: CNPG primary could not be determined"
    }
}

###############################################################################
# Discover actual PostgreSQL container.
#
# CNPG pods contain multiple containers. Explicitly selecting "postgres"
# prevents kubectl's Defaulted container message from becoming part of the
# validation behaviour.
###############################################################################

discover_postgres_container() {
    local containers

    containers="$(
        kube get pod \
            "${PRIMARY_POD}" \
            -n "${POSTGRES_NAMESPACE}" \
            -o jsonpath='{range .spec.containers[*]}{.name}{"\n"}{end}'
    )"

    printf '%s\n' "${containers}" |
        grep -Fxq "postgres" || {
        fail "Kubernetes infrastructure failure: primary pod '${PRIMARY_POD}' does not contain the PostgreSQL container"
    }

    PSQL_CONTAINER="postgres"
}

###############################################################################
# Read application credentials.
#
# Uses the existing canonical PostgreSQL application secret.
# Password is never printed.
###############################################################################

load_application_credentials() {
    local encoded_username
    local encoded_password

    encoded_username="$(
        kube get secret \
            "${POSTGRES_APP_SECRET}" \
            -n "${POSTGRES_NAMESPACE}" \
            -o jsonpath="{.data.username}" \
            2>/dev/null
    )" || {
        fail "Kubernetes infrastructure failure: unable to read username from application secret '${POSTGRES_APP_SECRET}'"
    }

    encoded_password="$(
        kube get secret \
            "${POSTGRES_APP_SECRET}" \
            -n "${POSTGRES_NAMESPACE}" \
            -o jsonpath="{.data.password}" \
            2>/dev/null
    )" || {
        fail "Kubernetes infrastructure failure: unable to read password from application secret '${POSTGRES_APP_SECRET}'"
    }

    [[ -n "${encoded_username}" ]] || {
        fail "Kubernetes infrastructure failure: application secret '${POSTGRES_APP_SECRET}' has no username"
    }

    [[ -n "${encoded_password}" ]] || {
        fail "Kubernetes infrastructure failure: application secret '${POSTGRES_APP_SECRET}' has no password"
    }

    APP_USERNAME="$(
        printf '%s' "${encoded_username}" |
            base64 --decode
    )" || {
        fail "Kubernetes infrastructure failure: unable to decode PostgreSQL application username"
    }

    APP_PASSWORD="$(
        printf '%s' "${encoded_password}" |
            base64 --decode
    )" || {
        fail "Kubernetes infrastructure failure: unable to decode PostgreSQL application password"
    }

    [[ -n "${APP_USERNAME}" ]] || {
        fail "Kubernetes infrastructure failure: decoded PostgreSQL application username is empty"
    }

    [[ -n "${APP_PASSWORD}" ]] || {
        fail "Kubernetes infrastructure failure: decoded PostgreSQL application password is empty"
    }
}

###############################################################################
# PostgreSQL execution helper
#
# Explicit TCP is intentional.
#
# A plain psql invocation inside a CNPG container uses the local Unix socket
# and can therefore select peer authentication. The repository application
# credential has been proven to work through TCP.
#
# No superuser access is required.
###############################################################################

psql_primary() {
    local database="$1"
    shift

    kube exec \
        -n "${POSTGRES_NAMESPACE}" \
        "${PRIMARY_POD}" \
        -c "${PSQL_CONTAINER}" \
        -- env "PGPASSWORD=${APP_PASSWORD}" \
        psql \
            -X \
            -v ON_ERROR_STOP=1 \
            -h 127.0.0.1 \
            -p "${POSTGRES_DEFAULT_PORT:-5432}" \
            -U "${APP_USERNAME}" \
            -d "${database}" \
            "$@"
}

###############################################################################
# Discover backup credential references from the LIVE CNPG Cluster.
#
# Do not maintain a provider -> secret mapping here.
#
# CNPG configuration is authoritative for what the deployed cluster actually
# references.
###############################################################################

discover_backup_secret() {
    local cluster_json
    local secret_records
    local secret_count
    local secret_name
    local secret_key

    cluster_json="$(
        kube get cluster.postgresql.cnpg.io \
            "${POSTGRES_CLUSTER_NAME}" \
            -n "${POSTGRES_NAMESPACE}" \
            -o json
    )" || {
        fail "Kubernetes infrastructure failure: unable to read live CNPG cluster configuration"
    }

    secret_records="$(
        printf '%s' "${cluster_json}" |
            jq -r '
                .spec.backup.barmanObjectStore // {} |
                [
                    (
                        .s3Credentials.accessKeyId? |
                        select(.name != null) |
                        [ .name, (.key // "") ] |
                        @tsv
                    ),
                    (
                        .s3Credentials.secretAccessKey? |
                        select(.name != null) |
                        [ .name, (.key // "") ] |
                        @tsv
                    ),
                    (
                        .azureCredentials.storageAccount? |
                        select(.name != null) |
                        [ .name, (.key // "") ] |
                        @tsv
                    ),
                    (
                        .azureCredentials.storageKey? |
                        select(.name != null) |
                        [ .name, (.key // "") ] |
                        @tsv
                    ),
                    (
                        .googleCredentials.applicationCredentials? |
                        select(.name != null) |
                        [ .name, (.key // "") ] |
                        @tsv
                    )
                ]
                | .[]
            '
    )" || {
        fail "Kubernetes infrastructure failure: unable to inspect live CNPG backup credential configuration"
    }

    secret_count="$(
        printf '%s\n' "${secret_records}" |
            awk 'NF {count++} END {print count+0}'
    )"

    [[ "${secret_count}" -gt 0 ]] || {
        fail "Kubernetes infrastructure failure: live CNPG cluster does not reference a supported backup credential secret"
    }

    BACKUP_SECRET_NAME="$(
        printf '%s\n' "${secret_records}" |
            awk -F'\t' 'NF {print $1; exit}'
    )"

    [[ -n "${BACKUP_SECRET_NAME}" ]] || {
        fail "Kubernetes infrastructure failure: live CNPG backup credential reference is empty"
    }

    while IFS=$'\t' read -r secret_name secret_key; do

        [[ -n "${secret_name}" ]] || continue

        if [[ "${secret_name}" != "${BACKUP_SECRET_NAME}" ]]; then
            fail "Kubernetes infrastructure failure: live CNPG backup configuration references multiple credential secrets"
        fi

        if [[ -n "${secret_key}" ]]; then
            BACKUP_SECRET_KEYS+=("${secret_key}")
        fi

    done <<< "${secret_records}"
}

###############################################################################
# Validate the live backup credential Secret.
###############################################################################

validate_backup_secret() {
    local secret_json
    local key

    secret_json="$(
        kube get secret \
            "${BACKUP_SECRET_NAME}" \
            -n "${POSTGRES_NAMESPACE}" \
            -o json
    )" || {
        fail "Kubernetes infrastructure failure: live CNPG configuration references backup secret '${BACKUP_SECRET_NAME}', but that secret is missing"
    }

    for key in "${BACKUP_SECRET_KEYS[@]}"; do

        [[ -n "${key}" ]] || continue

        printf '%s' "${secret_json}" |
            jq -e --arg key "${key}" '.data[$key] != null' >/dev/null || {
            fail "Kubernetes infrastructure failure: backup secret '${BACKUP_SECRET_NAME}' is missing required key '${key}'"
        }

    done
}

###############################################################################
# Banner
###############################################################################

echo
echo "=================================================="
echo " PostgreSQL Platform Validation"
echo "=================================================="

###############################################################################
# [1/10] Prerequisites
###############################################################################

echo
echo "[1/10] Validating prerequisites..."

command -v kubectl >/dev/null 2>&1 ||
    fail "kubectl not installed"

command -v psql >/dev/null 2>&1 ||
    fail "psql not installed"

command -v jq >/dev/null 2>&1 ||
    fail "jq not installed"

command -v base64 >/dev/null 2>&1 ||
    fail "base64 not installed"

command -v awk >/dev/null 2>&1 ||
    fail "awk not installed"

command -v grep >/dev/null 2>&1 ||
    fail "grep not installed"

kube get --raw=/readyz >/dev/null 2>&1 ||
    fail "Kubernetes infrastructure failure: Kubernetes API unavailable for scope '${SCOPE}'"

pass "Prerequisites validated"

###############################################################################
# [GUARD] Not-deployed short-circuit
#
# A missing namespace or missing CNPG Cluster resource means PostgreSQL was
# never deployed under this scope -- that is not an infrastructure failure,
# it is the expected state before DEPLOY has been run. Treat it as a clean
# skip (exit 0), matching the guard pattern already used by the MySQL/PXC
# validator, rather than surfacing it as a [FAIL] further down once the
# operator/cluster checks are reached.
###############################################################################

if ! kube get namespace "${POSTGRES_NAMESPACE}" >/dev/null 2>&1; then
    echo
    echo "[SKIP] Namespace '${POSTGRES_NAMESPACE}' does not exist -- PostgreSQL is not deployed under this scope."
    exit 0
fi

if ! kube get cluster.postgresql.cnpg.io \
    "${POSTGRES_CLUSTER_NAME}" \
    -n "${POSTGRES_NAMESPACE}" >/dev/null 2>&1
then
    echo
    echo "[SKIP] PostgreSQL cluster '${POSTGRES_CLUSTER_NAME}' does not exist in namespace '${POSTGRES_NAMESPACE}' -- not deployed under this scope."
    exit 0
fi

###############################################################################
# [2/10] CloudNativePG Operator
###############################################################################

echo
echo "[2/10] Validating CloudNativePG Operator..."

kube get namespace cnpg-system >/dev/null 2>&1 ||
    fail "Kubernetes infrastructure failure: cnpg-system namespace missing"

kube rollout status \
    deployment/cnpg-cloudnative-pg \
    -n cnpg-system \
    --timeout=180s >/dev/null 2>&1 ||
    fail "Kubernetes infrastructure failure: CloudNativePG operator unavailable"

pass "CloudNativePG operator ready"

###############################################################################
# [3/10] PostgreSQL Cluster
###############################################################################

echo
echo "[3/10] Validating PostgreSQL Cluster..."

kube get cluster.postgresql.cnpg.io \
    "${POSTGRES_CLUSTER_NAME}" \
    -n "${POSTGRES_NAMESPACE}" >/dev/null 2>&1 ||
    fail "Kubernetes infrastructure failure: PostgreSQL cluster '${POSTGRES_CLUSTER_NAME}' not found in namespace '${POSTGRES_NAMESPACE}'"

CLUSTER_PHASE="$(
    kube get cluster.postgresql.cnpg.io \
        "${POSTGRES_CLUSTER_NAME}" \
        -n "${POSTGRES_NAMESPACE}" \
        -o jsonpath='{.status.phase}'
)"

case "${CLUSTER_PHASE}" in
    "Cluster in healthy state"|"Healthy")
        ;;
    *)
        fail "Kubernetes infrastructure failure: PostgreSQL cluster '${POSTGRES_CLUSTER_NAME}' is not healthy (${CLUSTER_PHASE:-unknown})"
        ;;
esac

pass "Cluster healthy"

###############################################################################
# [4/10] Pods
###############################################################################

echo
echo "[4/10] Validating Pods..."

POD_NAMES="$(
    kube get pods \
        -n "${POSTGRES_NAMESPACE}" \
        -l "cnpg.io/cluster=${POSTGRES_CLUSTER_NAME}" \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'
)"

[[ -n "${POD_NAMES}" ]] ||
    fail "Kubernetes infrastructure failure: no PostgreSQL cluster pods found"

while IFS= read -r pod; do

    [[ -n "${pod}" ]] || continue

    ready="$(
        kube get pod \
            "${pod}" \
            -n "${POSTGRES_NAMESPACE}" \
            -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}'
    )"

    [[ "${ready}" == "True" ]] ||
        fail "Kubernetes infrastructure failure: PostgreSQL pod '${pod}' is not Ready"

done <<< "${POD_NAMES}"

pass "Pods Ready"

###############################################################################
# [5/10] Services
###############################################################################

echo
echo "[5/10] Validating Services..."

for service in \
    "${POSTGRES_CLUSTER_NAME}-rw" \
    "${POSTGRES_CLUSTER_NAME}-ro" \
    "${POSTGRES_CLUSTER_NAME}-r"
do

    kube get service \
        "${service}" \
        -n "${POSTGRES_NAMESPACE}" >/dev/null 2>&1 ||
        fail "Kubernetes infrastructure failure: missing service '${service}'"

done

pass "Services validated"

###############################################################################
# [6/10] Storage
###############################################################################

echo
echo "[6/10] Validating Storage..."

PVC_STATUS="$(
    kube get pvc \
        -n "${POSTGRES_NAMESPACE}" \
        -l "cnpg.io/cluster=${POSTGRES_CLUSTER_NAME}" \
        -o jsonpath='{range .items[*]}{.metadata.name}{"="}{.status.phase}{"\n"}{end}'
)"

[[ -n "${PVC_STATUS}" ]] ||
    fail "Kubernetes infrastructure failure: no PostgreSQL PVCs found"

if ! printf '%s\n' "${PVC_STATUS}" |
    awk -F= '$2 != "Bound" {bad=1} END {exit bad}'
then
    fail "Kubernetes infrastructure failure: one or more PostgreSQL PVCs are not Bound"
fi

pass "Storage validated"

###############################################################################
# [7/10] Secrets
###############################################################################

echo
echo "[7/10] Validating Secrets..."

kube get secret \
    "${POSTGRES_APP_SECRET}" \
    -n "${POSTGRES_NAMESPACE}" >/dev/null 2>&1 ||
    fail "Kubernetes infrastructure failure: application secret '${POSTGRES_APP_SECRET}' missing"

load_application_credentials

discover_backup_secret
validate_backup_secret

info "Live CNPG backup credential secret: ${BACKUP_SECRET_NAME}"

pass "Secrets validated"

###############################################################################
# [8/10] Connectivity
###############################################################################

echo
echo "[8/10] Validating Connectivity..."

discover_primary
discover_postgres_container

info "CNPG primary: ${PRIMARY_POD}"
info "PostgreSQL container: ${PSQL_CONTAINER}"

CONNECTIVITY_RESULT="$(
    psql_primary \
        "${POSTGRES_DATABASE}" \
        -Atqc \
        "SELECT current_database(), current_user, current_setting('server_version');"
)" || {
    fail "PostgreSQL connectivity failure: unable to connect to database '${POSTGRES_DATABASE}' on primary '${PRIMARY_POD}' using the repository application credential"
}

[[ -n "${CONNECTIVITY_RESULT}" ]] ||
    fail "PostgreSQL connectivity failure: PostgreSQL returned no connectivity result"

pass "Database connectivity validated"

###############################################################################
# [9/10] Monitoring User
###############################################################################

echo
echo "[9/10] Validating Monitoring User..."

###############################################################################
# Canonical monitoring role:
#
#   shared/env/postgres.env
#       POSTGRES_MONITOR_USER
#
# Existing repository creation contract:
#
#   create_monitoring_user.sh
#       CREATE ROLE ... LOGIN
#       GRANT pg_monitor
#       ALTER ROLE ... SET search_path = pg_catalog
#
# Existing New Relic validation contract also confirms:
#
#       pg_roles
#       pg_has_role(..., 'pg_monitor', 'MEMBER')
#
# Validation is strictly read-only.
###############################################################################

MONITORING_RESULT="$(
    psql_primary \
        "${POSTGRES_DATABASE}" \
        -Atqc \
        "SELECT
            rolname,
            rolcanlogin,
            pg_has_role(
                rolname,
                'pg_monitor',
                'MEMBER'
            ),
            COALESCE(
                (
                    SELECT string_agg(config, ',')
                    FROM unnest(
                        COALESCE(
                            pg_roles.rolconfig,
                            ARRAY[]::text[]
                        )
                    ) AS config
                ),
                ''
            )
         FROM pg_roles
         WHERE rolname = '${POSTGRES_MONITOR_USER}';"
)" || {
    fail "Monitoring role configuration failure: unable to query PostgreSQL role catalogs for '${POSTGRES_MONITOR_USER}'"
}

if [[ -z "${MONITORING_RESULT}" ]]; then
    fail "Monitoring role absence: expected role '${POSTGRES_MONITOR_USER}' does not exist in PostgreSQL"
fi

MONITOR_ROLE_NAME="$(
    printf '%s\n' "${MONITORING_RESULT}" |
        awk -F'|' '{print $1}'
)"

MONITOR_LOGIN="$(
    printf '%s\n' "${MONITORING_RESULT}" |
        awk -F'|' '{print $2}'
)"

MONITOR_PG_MONITOR="$(
    printf '%s\n' "${MONITORING_RESULT}" |
        awk -F'|' '{print $3}'
)"

MONITOR_ROLE_CONFIG="$(
    printf '%s\n' "${MONITORING_RESULT}" |
        awk -F'|' '{print $4}'
)"

[[ "${MONITOR_ROLE_NAME}" == "${POSTGRES_MONITOR_USER}" ]] || {
    fail "Monitoring role configuration failure: expected role '${POSTGRES_MONITOR_USER}', catalog returned '${MONITOR_ROLE_NAME}'"
}

[[ "${MONITOR_LOGIN}" == "t" ]] || {
    fail "Monitoring role configuration failure: role '${POSTGRES_MONITOR_USER}' does not have LOGIN enabled"
}

[[ "${MONITOR_PG_MONITOR}" == "t" ]] || {
    fail "Monitoring role configuration failure: role '${POSTGRES_MONITOR_USER}' is not a member of pg_monitor"
}

if ! printf '%s\n' "${MONITOR_ROLE_CONFIG}" |
    tr ',' '\n' |
    grep -Fxq 'search_path=pg_catalog'
then
    fail "Monitoring role configuration failure: role '${POSTGRES_MONITOR_USER}' does not have required search_path=pg_catalog"
fi

pass "Monitoring role '${POSTGRES_MONITOR_USER}' validated"

###############################################################################
# [10/10] Final platform validation
###############################################################################

echo
echo "[10/10] Final platform validation..."

FINAL_PHASE="$(
    kube get cluster.postgresql.cnpg.io \
        "${POSTGRES_CLUSTER_NAME}" \
        -n "${POSTGRES_NAMESPACE}" \
        -o jsonpath='{.status.phase}'
)"

case "${FINAL_PHASE}" in
    "Cluster in healthy state"|"Healthy")
        ;;
    *)
        fail "Kubernetes infrastructure failure: final PostgreSQL cluster state is '${FINAL_PHASE:-unknown}'"
        ;;
esac

FINAL_PRIMARY="$(
    kube get cluster.postgresql.cnpg.io \
        "${POSTGRES_CLUSTER_NAME}" \
        -n "${POSTGRES_NAMESPACE}" \
        -o jsonpath='{.status.currentPrimary}'
)"

[[ -n "${FINAL_PRIMARY}" ]] ||
    fail "Kubernetes infrastructure failure: CNPG has no current primary during final validation"

FINAL_PRIMARY_READY="$(
    kube get pod \
        "${FINAL_PRIMARY}" \
        -n "${POSTGRES_NAMESPACE}" \
        -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}'
)"

[[ "${FINAL_PRIMARY_READY}" == "True" ]] ||
    fail "Kubernetes infrastructure failure: final CNPG primary '${FINAL_PRIMARY}' is not Ready"

pass "Final PostgreSQL platform validation passed"

echo
echo "=================================================="
echo " PostgreSQL Platform Validation: PASS"
echo "=================================================="
echo

exit 0
