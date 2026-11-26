#!/usr/bin/env bash
#
# MYSQL (PXC) KUBERNETES PITR ASSESSMENT
#
# Operator-native customer-order PITR assessment using:
#
#   Percona XtraDB Cluster
#   Percona Operator for MySQL
#   PerconaXtraDBClusterBackup
#   PerconaXtraDBClusterRestore
#   Operator PITR binlog collector
#   Provider-native S3-compatible backup storage
#
# Assessment contract:
#
#   1. Validate PXC/PITR readiness
#   2. Prepare canonical assessment fixture
#   3. Seed baseline orders 5001,5002,5003
#   4. Take real full backup
#   5. Insert PITR marker 9999
#   6. Establish deterministic recovery-target timestamp, strictly
#      after the marker's own commit (database server clock, not the
#      client's), so the marker's own row is guaranteed to survive a
#      restore whose upper bound may be exclusive.
#   7. Insert post-marker order 10000, verifying it strictly follows
#      the recovery target already captured in step 6.
#   8. Allow binlog collector to archive activity
#   9. Perform operator-native PITR restore
#  10. Wait for complete PXC/Galera recovery
#  11. Validate per-order recovery and print a scorecard:
#
#       5001  Present
#       5002  Present
#       5003  Present
#       9999  Present
#       10000 Absent
#
# IMPORTANT:
#
# PerconaXtraDBClusterRestore restores IN PLACE into spec.pxcCluster.
# HAProxy/PITR/PXC pods may be removed and recreated by the operator during
# restore. This script therefore validates the PXC CR and MySQL connectivity
# after restore rather than assuming pod identity survives.
#
# This script is designed to be safely repeatable against the dedicated
# assessment database.
#

set -Eeuo pipefail
ASSESSMENT_START_UTC="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"

# dbplat-clean-start: every test starts from the same clean state -- unfinished restores,
# clones, replication replicas, older runs and the workload of mysql are stopped first
# (scripts/runtime/stop_inflight.sh). Nested runs skip it; the caller is never stopped.
if [[ -z "${DBPLAT_CLEAN_START:-}" ]]; then
    export DBPLAT_CLEAN_START=1
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/scripts/runtime/stop_inflight.sh" --db mysql --caller $$ || true
fi

###############################################################################
# PATHS
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

MYSQL_ENV="${ROOT_DIR}/shared/env/mysql.env"
MYSQL_SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/mysql_secrets.env"

ASSESSMENT_DIR="${ROOT_DIR}/db-platform/common/assessments/customer-order-assessment/mysql"

###############################################################################
# ENVIRONMENT
###############################################################################

if [[ ! -f "${MYSQL_ENV}" ]]; then
    echo "[ERROR] MySQL environment file not found:"
    echo "        ${MYSQL_ENV}"
    exit 1
fi

# shellcheck disable=SC1090
source "${MYSQL_ENV}"

NAMESPACE="${MYSQL_NAMESPACE:-mysql}"
CLUSTER_NAME="${PXC_CLUSTER_NAME:-pxc-db}"

DATABASE="${ASSESSMENT_DATABASE:-assessmentdb}"
SCOPE_FILE="${ROOT_DIR}/runtime/state/scope.json"

read_active_provider() {

    # Explicit provider supplied by the orchestrator takes precedence.
    # This allows GCP/AWS/Azure orchestrators to run PITR against their
    # provider-specific backup storage even when scope.json still records
    # the user's local Kubernetes scope.

    if [[ -n "${CLOUD_PROVIDER:-}" ]]; then
        case "${CLOUD_PROVIDER}" in
            docker|kubernetes)
                echo "local"
                return
                ;;
            local|aws|azure|gcp)
                echo "${CLOUD_PROVIDER}"
                return
                ;;
            *)
                echo "[ERROR] Unsupported CLOUD_PROVIDER: ${CLOUD_PROVIDER}" >&2
                return 1
                ;;
        esac
    fi

    if [[ ! -f "${SCOPE_FILE}" ]]; then
        echo "local"
        return
    fi

    python3 - "${SCOPE_FILE}" <<'PY_PROVIDER'
import json
import sys

try:
    with open(sys.argv[1]) as f:
        provider = json.load(f).get("provider", "local")
except Exception:
    provider = "local"

if provider in {"docker", "kubernetes"}:
    provider = "local"

if provider not in {"local", "aws", "azure", "gcp"}:
    provider = "local"

print(provider)
PY_PROVIDER
}

CLOUD_PROVIDER="$(read_active_provider)"

case "${CLOUD_PROVIDER}" in
    gcp)
        STORAGE_NAME="gcp-backup"
        ;;
    aws)
        STORAGE_NAME="s3-backup"
        ;;
    azure)
        STORAGE_NAME="azure-backup"
        ;;
    local)
        STORAGE_NAME="minio-backup"
        ;;
    *)
        echo "[ERROR] Unsupported provider: ${CLOUD_PROVIDER}"
        exit 1
        ;;
esac

ARCHIVE_WAIT_SECONDS="${MYSQL_PITR_ARCHIVE_WAIT_SECONDS:-60}"
CLUSTER_READY_TIMEOUT="${MYSQL_CLUSTER_READY_TIMEOUT:-600}"
MYSQL_READY_TIMEOUT="${MYSQL_READY_TIMEOUT:-300}"
RESTORE_TIMEOUT="${MYSQL_RESTORE_TIMEOUT:-600}"
BACKUP_TIMEOUT="${MYSQL_BACKUP_TIMEOUT:-300}"

###############################################################################
# LOGGING
###############################################################################

RESOURCE_LOG_DIR="${RESOURCE_LOG_DIR:-${ROOT_DIR}/runtime/logs/mysql}"

# FIX (this session): was hardcoded to the literal "kubernetes"
# regardless of which real scope the run was actually against --
# confirmed live via the UI Scoreboard: a genuine, successful GCP PITR
# run (5/5 PASS) still showed NOT_RUN under the GCP column, because
# evidence always landed in .../evidence/kubernetes/ instead of
# .../evidence/gcp/. ui/backend/routes/scoreboard.go (fixed earlier
# this session) already looks in a per-scope directory for each of the
# 6 real scopes (docker/kubernetes/vm/aws/azure/gcp) -- this was the
# other half of that fix that hadn't been applied yet: the script
# writing evidence needs to write to the SAME scope-named directory the
# scoreboard actually reads from. Same state.env-first,
# scope.json-fallback resolution already proven in
# db-platform/postgres/deploy/kubernetes/{validate,destroy}.sh this
# session, adapted here since this script has no equivalent state.env
# of its own (PITR runs don't write one) -- scope.json alone is the
# right source of truth for "what scope is this run happening in" here.
SCOPE_FILE="${ROOT_DIR}/runtime/state/scope.json"
EVIDENCE_SCOPE="$(
    python3 -c "
import json
try:
    with open('${SCOPE_FILE}') as f:
        print(json.load(f).get('provider', 'docker'))
except Exception:
    print('docker')
"
)"

case "${EVIDENCE_SCOPE}" in
    docker|kubernetes|aws|azure|gcp)
        ;;
    *)
        echo "[ERROR] Unsupported evidence scope: ${EVIDENCE_SCOPE}"
        exit 1
        ;;
esac

EVIDENCE_DIR="${ROOT_DIR}/db-platform/mysql/runtime/evidence/${EVIDENCE_SCOPE}"

mkdir -p "${RESOURCE_LOG_DIR}"
mkdir -p "${EVIDENCE_DIR}"

RUN_TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
LOG_FILE="${RESOURCE_LOG_DIR}/pitr_demo_${RUN_TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# ERROR HANDLER
###############################################################################

on_error() {
    local EXIT_CODE=$?
    local LINE_NUMBER="${1:-unknown}"

    trap - ERR

    echo
    echo "=================================================="
    echo " MYSQL KUBERNETES PITR ASSESSMENT FAILED"
    echo "=================================================="
    echo
    echo "[ERROR] Exit code : ${EXIT_CODE}"
    echo "[ERROR] Line      : ${LINE_NUMBER}"
    echo "[INFO]  Log       : ${LOG_FILE}"
    echo

    echo "[INFO] Current PXC status:"
    kubectl get pxc "${CLUSTER_NAME}" -n "${NAMESPACE}" 2>/dev/null || true

    echo
    echo "[INFO] Current MySQL namespace pods:"
    kubectl get pods -n "${NAMESPACE}" -o wide 2>/dev/null || true

    exit "${EXIT_CODE}"
}

trap 'on_error ${LINENO}' ERR

###############################################################################
# HELPERS
###############################################################################

require_command() {
    local COMMAND="$1"

    if ! command -v "${COMMAND}" >/dev/null 2>&1; then
        echo "[ERROR] Required command not found: ${COMMAND}"
        exit 1
    fi
}

get_primary() {
    local POD

    POD="$(
        kubectl get pods \
            -n "${NAMESPACE}" \
            -l "app.kubernetes.io/instance=${CLUSTER_NAME},app.kubernetes.io/component=pxc" \
            -o jsonpath='{range .items[?(@.status.phase=="Running")]}{.metadata.name}{"\n"}{end}' \
            2>/dev/null |
        head -n 1
    )"

    printf '%s\n' "${POD}"
}

mysql_exec() {
    local QUERY="$1"
    local POD

    POD="$(get_primary)"

    if [[ -z "${POD}" ]]; then
        echo "[ERROR] No running PXC member found"
        return 1
    fi

    kubectl exec \
        -n "${NAMESPACE}" \
        "${POD}" \
        -c pxc \
        -- \
        mysql \
        -uroot \
        -p"${MYSQL_ROOT_PASSWORD}" \
        -N \
        -B \
        -e "${QUERY}"
}

mysql_database_exec() {
    local QUERY="$1"
    local POD

    POD="$(get_primary)"

    if [[ -z "${POD}" ]]; then
        echo "[ERROR] No running PXC member found"
        return 1
    fi

    kubectl exec \
        -n "${NAMESPACE}" \
        "${POD}" \
        -c pxc \
        -- \
        mysql \
        -uroot \
        -p"${MYSQL_ROOT_PASSWORD}" \
        -N \
        -B \
        "${DATABASE}" \
        -e "${QUERY}"
}

run_sql_file() {
    local FILE="$1"
    local POD

    if [[ ! -f "${FILE}" ]]; then
        echo "[ERROR] SQL file not found:"
        echo "        ${FILE}"
        return 1
    fi

    POD="$(get_primary)"

    if [[ -z "${POD}" ]]; then
        echo "[ERROR] No running PXC member found"
        return 1
    fi

    kubectl exec \
        -i \
        -n "${NAMESPACE}" \
        "${POD}" \
        -c pxc \
        -- \
        mysql \
        -uroot \
        -p"${MYSQL_ROOT_PASSWORD}" \
        "${DATABASE}" \
        < "${FILE}"
}

wait_for_cluster_ready() {
    local TIMEOUT="${1:-600}"
    local ELAPSED=0

    #
    # Do not use the Percona Operator CR readiness fields as the primary
    # readiness gate here. In this deployment they can remain:
    #
    #   state=initializing
    #   status=initializing
    #   pxc=1/3
    #
    # while all PXC members are actually Ready and Galera is already
    # Primary/Synced.
    #
    # The authoritative PITR readiness contract is therefore:
    #
    #   1. Discover the desired PXC size from the CR spec.
    #   2. Every expected PXC Pod is Ready.
    #   3. Every PXC member reports:
    #        wsrep_ready=ON
    #        wsrep_local_state_comment=Synced
    #        wsrep_cluster_status=Primary
    #        wsrep_cluster_size=<desired size>
    #
    # This is the same runtime contract used by the corrected PXC
    # deployment health check.
    #

    local EXPECTED_SIZE

    EXPECTED_SIZE="$(
        kubectl get pxc "${CLUSTER_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.spec.pxc.size}' \
            2>/dev/null || true
    )"

    if ! [[ "${EXPECTED_SIZE}" =~ ^[0-9]+$ ]] ||
       [[ "${EXPECTED_SIZE}" -le 0 ]]; then
        echo "[ERROR] Unable to determine desired PXC size from .spec.pxc.size"
        return 1
    fi

    while [[ "${ELAPSED}" -lt "${TIMEOUT}" ]]; do
        local PODS_READY
        local POD_COUNT
        local ALL_READY=1
        local POD
        local WSREP

        POD_COUNT="$(
            kubectl get pods \
                -n "${NAMESPACE}" \
                -l "app.kubernetes.io/instance=${CLUSTER_NAME},app.kubernetes.io/component=pxc" \
                --no-headers \
                2>/dev/null |
            awk '$3 == "Running" {count++} END {print count+0}'
        )"

        PODS_READY="$(
            kubectl get pods \
                -n "${NAMESPACE}" \
                -l "app.kubernetes.io/instance=${CLUSTER_NAME},app.kubernetes.io/component=pxc" \
                -o json \
                2>/dev/null |
            jq '
                [
                    .items[]?
                    | select(
                        any(
                            .status.containerStatuses[]?;
                            .name == "pxc" and .ready == true
                        )
                    )
                ]
                | length
            ' 2>/dev/null || echo 0
        )"

        if [[ "${PODS_READY}" -ne "${EXPECTED_SIZE}" ]]; then
            echo "[INFO] Waiting for PXC Pods: ready=${PODS_READY}/${EXPECTED_SIZE}"
            sleep 5
            ELAPSED=$((ELAPSED + 5))
            continue
        fi

        while IFS= read -r POD; do
            [[ -n "${POD}" ]] || continue

            if ! kubectl get pod "${POD}" \
                -n "${NAMESPACE}" >/dev/null 2>&1; then
                ALL_READY=0
                break
            fi

            # FIX (this session): the previous query here used
            # SELECT @@wsrep_ready, @@wsrep_local_state_comment, ... and
            # parsed the single resulting row with one
            # `read -r A B C D` -- confirmed broken against this proven,
            # working command run directly:
            #
            #   mysql ... -e "SHOW STATUS WHERE Variable_name IN (
            #       'wsrep_ready','wsrep_local_state_comment',
            #       'wsrep_cluster_status','wsrep_cluster_size');"
            #
            # SHOW STATUS returns FOUR separate Variable_name/Value
            # lines (tab-separated under -N -B), not one row of four
            # columns -- a single `read` across that output was never
            # going to parse correctly. Now uses the exact proven query
            # and parses each Variable_name/Value line independently by
            # key, order-independent, rather than assuming a fixed
            # column position.
            WSREP="$(
                kubectl exec \
                    -n "${NAMESPACE}" \
                    "${POD}" \
                    -c pxc \
                    -- \
                    mysql \
                    -uroot \
                    -p"${MYSQL_ROOT_PASSWORD}" \
                    -N \
                    -B \
                    -e "
                        SHOW STATUS WHERE Variable_name IN (
                            'wsrep_ready',
                            'wsrep_local_state_comment',
                            'wsrep_cluster_status',
                            'wsrep_cluster_size'
                        );
                    " \
                    2>/dev/null || true
            )"

            if [[ -z "${WSREP}" ]]; then
                ALL_READY=0
                echo "[INFO] ${POD}: unable to query WSREP state"
                continue
            fi

            local WSREP_READY=""
            local WSREP_STATE=""
            local WSREP_STATUS=""
            local WSREP_SIZE=""
            local VAR_NAME
            local VAR_VALUE

            while IFS=$'\t' read -r VAR_NAME VAR_VALUE; do
                case "${VAR_NAME}" in
                    wsrep_ready)
                        WSREP_READY="${VAR_VALUE}"
                        ;;
                    wsrep_local_state_comment)
                        WSREP_STATE="${VAR_VALUE}"
                        ;;
                    wsrep_cluster_status)
                        WSREP_STATUS="${VAR_VALUE}"
                        ;;
                    wsrep_cluster_size)
                        WSREP_SIZE="${VAR_VALUE}"
                        ;;
                esac
            done <<< "${WSREP}"

            if [[ "${WSREP_READY}" != "ON" ]] ||
               [[ "${WSREP_STATE}" != "Synced" ]] ||
               [[ "${WSREP_STATUS}" != "Primary" ]] ||
               [[ "${WSREP_SIZE}" != "${EXPECTED_SIZE}" ]]; then

                ALL_READY=0

                echo "[INFO] ${POD}: wsrep_ready=${WSREP_READY:-unknown} state=${WSREP_STATE:-unknown} status=${WSREP_STATUS:-unknown} cluster=${WSREP_SIZE:-unknown}/${EXPECTED_SIZE}"
            fi
        done < <(
            kubectl get pods \
                -n "${NAMESPACE}" \
                -l "app.kubernetes.io/instance=${CLUSTER_NAME},app.kubernetes.io/component=pxc" \
                -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' \
                2>/dev/null
        )

        if [[ "${ALL_READY}" -eq 1 ]]; then
            echo "[INFO] PXC Pods       : ${PODS_READY}/${EXPECTED_SIZE} Ready"
            echo "[INFO] WSREP          : all members Synced"
            echo "[INFO] Cluster status : Primary"
            echo "[INFO] Cluster size   : ${EXPECTED_SIZE}/${EXPECTED_SIZE}"
            echo "[INFO] WSREP ready    : all members ON"
            echo "[OK] PXC cluster ready"

            return 0
        fi

        echo "[INFO] Waiting for PXC WSREP convergence: pods=${PODS_READY}/${EXPECTED_SIZE} running=${POD_COUNT}/${EXPECTED_SIZE}"

        sleep 5
        ELAPSED=$((ELAPSED + 5))
    done

    return 1
}

wait_for_mysql() {
    local TIMEOUT="${1:-300}"
    local ELAPSED=0

    while [[ "${ELAPSED}" -lt "${TIMEOUT}" ]]; do

        if mysql_exec "SELECT 1;" >/dev/null 2>&1; then
            return 0
        fi

        echo "[INFO] Waiting for MySQL connectivity..."

        sleep 5
        ELAPSED=$((ELAPSED + 5))
    done

    return 1
}

wait_for_pitr_collector() {
    local TIMEOUT="${1:-300}"
    local ELAPSED=0

    while [[ "${ELAPSED}" -lt "${TIMEOUT}" ]]; do
        local POD
        local READY

        POD="$(
            kubectl get pods \
                -n "${NAMESPACE}" \
                -l "app.kubernetes.io/instance=${CLUSTER_NAME},app.kubernetes.io/component=pitr" \
                -o jsonpath='{.items[0].metadata.name}' \
                2>/dev/null || true
        )"

        if [[ -n "${POD}" ]]; then
            READY="$(
                kubectl get pod "${POD}" \
                    -n "${NAMESPACE}" \
                    -o jsonpath='{.status.containerStatuses[0].ready}' \
                    2>/dev/null || true
            )"

            if [[ "${READY}" == "true" ]]; then
                echo "[INFO] PITR collector : ${POD}"
                echo "[INFO] PITR ready     : true"
                return 0
            fi
        fi

        echo "[INFO] Waiting for PITR collector readiness..."

        sleep 5
        ELAPSED=$((ELAPSED + 5))
    done


    return 1
}

is_benign_garbd_crash() {
    local BACKUP="$1"
    local POD
    local POD_LOGS

    POD="$(
        kubectl get pods \
            -n "${NAMESPACE}" \
            -l "percona.com/backup-name=${BACKUP}" \
            -o jsonpath='{.items[0].metadata.name}' \
            2>/dev/null || true
    )"

    [[ -z "${POD}" ]] && return 1


    POD_LOGS="$(
        kubectl logs \
            "${POD}" \
            -n "${NAMESPACE}" \
            -c xtrabackup \
            2>/dev/null || true
    )"

    [[ -z "${POD_LOGS}" ]] && return 1

    if printf '%s\n' "${POD_LOGS}" | grep -q "Backup finished" &&
       printf '%s\n' "${POD_LOGS}" |
           grep -qE 'garbd exited with 134|free\(\): invalid pointer'; then
        return 0
    fi

    return 1
}

# Database-server-clock epoch, used for every timestamp/ordering decision
# in this script -- never the client machine's own clock.
server_epoch() {
    mysql_exec "SELECT UNIX_TIMESTAMP(NOW());"
}

###############################################################################
# HEADER
###############################################################################

echo
echo "=================================================="
echo " MYSQL KUBERNETES PITR DEMONSTRATION"
echo "=================================================="
echo
echo "[INFO] Namespace    : ${NAMESPACE}"
echo "[INFO] Cluster      : ${CLUSTER_NAME}"
echo "[INFO] Database     : ${DATABASE}"
echo "[INFO] Provider     : ${CLOUD_PROVIDER}"
echo "[INFO] Storage      : ${STORAGE_NAME}"
echo "[INFO] Assessment   : customer-order-assessment"
echo "[INFO] Archive wait : ${ARCHIVE_WAIT_SECONDS}s"
echo "[INFO] Log          : ${LOG_FILE}"
echo

###############################################################################
# STEP 0 — PREREQUISITES
###############################################################################

echo "[STEP 0] Validate prerequisites"
echo

require_command kubectl
require_command sed
require_command grep
require_command tr

for FILE in \
    "${ASSESSMENT_DIR}/schema.sql" \
    "${ASSESSMENT_DIR}/seed.sql" \
    "${ASSESSMENT_DIR}/pitr_marker.sql" \
    "${ASSESSMENT_DIR}/post_pitr.sql" \
    "${ASSESSMENT_DIR}/validation.sql"
do
    if [[ ! -f "${FILE}" ]]; then
        echo "[ERROR] Required assessment SQL missing:"
        echo "        ${FILE}"
        exit 1
    fi
done

if [[ ! -f "${MYSQL_SECRETS_ENV}" ]]; then
    echo "[ERROR] MySQL runtime secrets not found:"
    echo "        ${MYSQL_SECRETS_ENV}"
    echo
    echo "[INFO] Deploy MySQL first."
    exit 1
fi

# shellcheck disable=SC1090
source "${MYSQL_SECRETS_ENV}"

if [[ -z "${MYSQL_ROOT_PASSWORD:-}" ]]; then
    echo "[ERROR] MYSQL_ROOT_PASSWORD is empty"
    exit 1
fi

# FIX (this session): the MYSQL_ROOT_PASSWORD sourced from
# MYSQL_SECRETS_ENV above was confirmed stale against the live PXC
# cluster -- ERROR 1045 (28000): Access denied for user 'root'@'localhost'
# -- while the same query authenticated successfully using the value
# actually stored in the live Kubernetes Secret pxc-db-secrets (key:
# root, namespace: ${NAMESPACE}). Per the working rules for this task,
# that live Secret is now the authoritative source for
# MYSQL_ROOT_PASSWORD for the remainder of this PITR run -- overriding
# whatever mysql_secrets.env cached. Retrieved fresh at runtime; never
# echoed, logged, or persisted anywhere in this script.
LIVE_ROOT_PASSWORD="$(
    kubectl get secret pxc-db-secrets \
        -n "${NAMESPACE}" \
        -o jsonpath='{.data.root}' \
        2>/dev/null | base64 --decode 2>/dev/null || true
)"

if [[ -z "${LIVE_ROOT_PASSWORD}" ]]; then
    echo "[ERROR] Unable to retrieve live root credential from Secret pxc-db-secrets"
    echo "[ERROR] Namespace: ${NAMESPACE}"
    exit 1
fi

MYSQL_ROOT_PASSWORD="${LIVE_ROOT_PASSWORD}"
unset LIVE_ROOT_PASSWORD

echo "[OK] Live root credential resolved from Kubernetes Secret pxc-db-secrets"

echo "[OK] Prerequisites available"

###############################################################################
# STEP 1 — CLUSTER HEALTH
###############################################################################

echo
echo "[STEP 1] Validate PXC cluster health"
echo

if ! kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1; then
    echo "[ERROR] Kubernetes namespace does not exist: ${NAMESPACE}"
    exit 1
fi

if ! kubectl get pxc "${CLUSTER_NAME}" \
    -n "${NAMESPACE}" >/dev/null 2>&1; then

    echo "[ERROR] PXC cluster does not exist:"
    echo "        ${NAMESPACE}/${CLUSTER_NAME}"
    exit 1
fi

if ! wait_for_cluster_ready "${CLUSTER_READY_TIMEOUT}"; then
    echo "[ERROR] PXC cluster failed readiness validation"

    kubectl get pxc "${CLUSTER_NAME}" -n "${NAMESPACE}" || true
    kubectl get pods -n "${NAMESPACE}" -o wide || true

    exit 1
fi

if ! wait_for_mysql "${MYSQL_READY_TIMEOUT}"; then
    echo "[ERROR] MySQL did not become reachable"
    exit 1
fi

echo "[OK] PXC cluster ready"

###############################################################################
# STEP 2 — VERIFY PITR
###############################################################################

echo
# Second guard: recover the scope-matched collector before waiting on readiness.
bash "${ROOT_DIR}/db-platform/mysql/pitr/kubernetes/recover_pitr_service.sh"

echo "[STEP 2] Validate PITR configuration and collector"
echo

PITR_ENABLED="$(
    kubectl get pxc "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.spec.backup.pitr.enabled}'
)"

PITR_STORAGE="$(
    kubectl get pxc "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.spec.backup.pitr.storageName}'
)"

if [[ "${PITR_ENABLED}" != "true" ]]; then
    echo "[ERROR] PXC PITR is not enabled"
    exit 1
fi

if [[ "${PITR_STORAGE}" != "${STORAGE_NAME}" ]]; then
    echo "[ERROR] Unexpected PITR storage"
    echo "[INFO] Expected : ${STORAGE_NAME}"
    echo "[INFO] Actual   : ${PITR_STORAGE}"
    exit 1
fi

echo "[OK] PITR enabled"
echo "[INFO] PITR storage: ${PITR_STORAGE}"

if ! wait_for_pitr_collector 300; then
    echo "[ERROR] PITR collector failed to become ready"
    echo "[ERROR] PITR collector diagnostics"
    PITR_POD="$(kubectl -n "${NAMESPACE}" get pods -l app.kubernetes.io/component=pitr -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
    if [[ -n "${PITR_POD}" ]]; then
        kubectl -n "${NAMESPACE}" logs "${PITR_POD}" -c pitr --tail=100 2>&1 || true
        kubectl -n "${NAMESPACE}" describe pod "${PITR_POD}" 2>&1 || true
    fi

    kubectl get pods -n "${NAMESPACE}" -o wide || true

    exit 1
fi

echo "[OK] PITR collector ready"

###############################################################################
# STEP 3 — IDEMPOTENT FIXTURE PREPARATION
###############################################################################

echo
echo "[STEP 3] Prepare canonical assessment fixture"
echo

mysql_exec "CREATE DATABASE IF NOT EXISTS \`${DATABASE}\`;"

run_sql_file "${ASSESSMENT_DIR}/schema.sql"

#
# Canonical assessment reset.
#
# This is intentionally performed before seed.sql so that ordinary INSERT
# statements remain safely repeatable.
#
mysql_database_exec "
DELETE FROM customer_orders
WHERE order_id IN (5001,5002,5003,9999,10000);
"

run_sql_file "${ASSESSMENT_DIR}/seed.sql"

BASELINE_IDS="$(
    mysql_database_exec "
        SELECT order_id
        FROM customer_orders
        WHERE order_id IN (5001,5002,5003)
        ORDER BY order_id;
    "
)"

EXPECTED_BASELINE_IDS="5001
5002
5003"

if [[ "${BASELINE_IDS}" != "${EXPECTED_BASELINE_IDS}" ]]; then
    echo "[ERROR] Baseline seed validation failed"
    echo
    echo "Expected:"
    printf '%s\n' "${EXPECTED_BASELINE_IDS}"
    echo
    echo "Actual:"
    printf '%s\n' "${BASELINE_IDS}"
    exit 1
fi

echo "[OK] Baseline seeded"

###############################################################################
# STEP 4 — FULL BACKUP
###############################################################################

echo
echo "[STEP 4] Trigger real PXC backup"
echo

MAX_BACKUP_ATTEMPTS=3
BACKUP_ATTEMPT=1
BACKUP_STATE=""
BACKUP_NAME=""

while [[ "${BACKUP_ATTEMPT}" -le "${MAX_BACKUP_ATTEMPTS}" ]]; do

    BACKUP_NAME="pitr-demo-${CLUSTER_NAME}-$(date +%s)"

    echo "[INFO] Backup attempt ${BACKUP_ATTEMPT}/${MAX_BACKUP_ATTEMPTS}"
    echo "[INFO] Backup name: ${BACKUP_NAME}"

    cat <<EOF_BACKUP | kubectl apply -f -
apiVersion: pxc.percona.com/v1
kind: PerconaXtraDBClusterBackup
metadata:
  name: ${BACKUP_NAME}
  namespace: ${NAMESPACE}
spec:
  pxcCluster: ${CLUSTER_NAME}
  storageName: ${STORAGE_NAME}

  activeDeadlineSeconds: 240
EOF_BACKUP

    ELAPSED=0
    BACKUP_STATE=""

    while [[ "${ELAPSED}" -lt "${BACKUP_TIMEOUT}" ]]; do

        BACKUP_STATE="$(
            kubectl get perconaxtradbclusterbackup \
                "${BACKUP_NAME}" \
                -n "${NAMESPACE}" \
                -o jsonpath='{.status.state}' \
                2>/dev/null || true
        )"

        echo "[INFO] Backup state: ${BACKUP_STATE:-pending}"

        case "${BACKUP_STATE}" in
            Succeeded|Failed)
                break
                ;;
        esac

        sleep 5
        ELAPSED=$((ELAPSED + 5))
    done

    if [[ "${BACKUP_STATE}" == "Succeeded" ]]; then
        break
    fi


    if [[ "${BACKUP_STATE}" == "Failed" ]] &&
       is_benign_garbd_crash "${BACKUP_NAME}"; then

        echo
        echo "[WARN] Backup payload completed but garbd failed during shutdown"
        echo "[INFO] Retrying known operator-side failure"
        echo

        kubectl delete perconaxtradbclusterbackup \
            "${BACKUP_NAME}" \
            -n "${NAMESPACE}" \
            --ignore-not-found=true \
            >/dev/null 2>&1 || true

        BACKUP_ATTEMPT=$((BACKUP_ATTEMPT + 1))

        sleep 5
        continue
    fi

    break
done

if [[ "${BACKUP_STATE}" != "Succeeded" ]]; then
    echo "[ERROR] Backup failed"
    echo "[INFO] Last state: ${BACKUP_STATE:-unknown}"

    kubectl describe perconaxtradbclusterbackup \
        "${BACKUP_NAME}" \
        -n "${NAMESPACE}" || true

    exit 1
fi

echo "[OK] Backup completed: ${BACKUP_NAME}"

# dbplat-pitr-trim: a restore reads EVERY stored change-log file (~30 s each). Files from
# before this fresh backup are never needed by this restore: delete them (2 min margin).
echo
echo "[STEP 4b] Trim stored change logs older than this backup"
BACKUP_EPOCH="${BACKUP_NAME##*-}"
if [[ "${BACKUP_EPOCH}" =~ ^[0-9]{10}$ ]]; then
    MYSQL_NAMESPACE="${NAMESPACE}" MYSQL_CLUSTER_NAME="${CLUSTER_NAME}" \
        bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/trim_pitr_binlogs.sh" "$((BACKUP_EPOCH - 120))" || true
else
    echo "[WARN] backup time unknown -- change logs not trimmed"
fi

###############################################################################
# STEP 5 — PITR MARKER
###############################################################################

echo
echo "[STEP 5] Insert PITR marker — order 9999"
echo

mysql_database_exec "
DELETE FROM customer_orders
WHERE order_id=9999;
"

run_sql_file "${ASSESSMENT_DIR}/pitr_marker.sql"

MARKER_PRESENT="$(
    mysql_database_exec "
        SELECT COUNT(*)
        FROM customer_orders
        WHERE order_id=9999;
    "
)"

if [[ "${MARKER_PRESENT}" != "1" ]]; then
    echo "[ERROR] PITR marker 9999 was not created"
    exit 1
fi

MARKER_TIMESTAMP="$(
    mysql_database_exec "
        SELECT DATE_FORMAT(
            created_at,
            '%Y-%m-%d %H:%i:%s'
        )
        FROM customer_orders
        WHERE order_id=9999;
    "
)"

MARKER_EPOCH="$(
    mysql_database_exec "
        SELECT UNIX_TIMESTAMP(created_at)
        FROM customer_orders
        WHERE order_id=9999;
    "
)"

if [[ -z "${MARKER_TIMESTAMP}" || -z "${MARKER_EPOCH}" ]]; then
    echo "[ERROR] Unable to determine PITR marker timestamp"
    exit 1
fi

echo "[OK] PITR marker created"
echo "[INFO] Marker timestamp : ${MARKER_TIMESTAMP}"
echo "[INFO] Marker epoch     : ${MARKER_EPOCH}"

###############################################################################
# STEP 6 — RECOVERY TARGET (STRICTLY AFTER THE MARKER'S OWN COMMIT)
###############################################################################

echo
echo "[STEP 6] Establish recovery-target timestamp strictly after the marker"
echo

# The recovery target is deliberately NOT the marker row's own created_at.
# Percona's pitr.type=date restore may treat the target as an exclusive
# upper bound -- setting the target to the marker's own commit second risks
# excluding the marker itself. Instead: wait for the database server's own
# clock (never the client's) to advance to a NEW second strictly after
# MARKER_EPOCH, and capture RECOVERY_TARGET at that later point.
BOUNDARY_ELAPSED=0
RECOVERY_TARGET_EPOCH=""

while [[ "${BOUNDARY_ELAPSED}" -lt 30 ]]; do

    RECOVERY_TARGET_EPOCH="$(server_epoch)"


    if [[ "${RECOVERY_TARGET_EPOCH}" =~ ^[0-9]+$ ]] &&
       (( RECOVERY_TARGET_EPOCH > MARKER_EPOCH )); then
        break
    fi

    sleep 1
    BOUNDARY_ELAPSED=$((BOUNDARY_ELAPSED + 1))
done

if ! [[ "${RECOVERY_TARGET_EPOCH}" =~ ^[0-9]+$ ]] ||
   (( RECOVERY_TARGET_EPOCH <= MARKER_EPOCH )); then

    echo "[ERROR] Could not establish a recovery-target timestamp after the marker"
    exit 1
fi

RECOVERY_TARGET="$(
    mysql_exec "
        SELECT DATE_FORMAT(
            FROM_UNIXTIME(${RECOVERY_TARGET_EPOCH}),
            '%Y-%m-%d %H:%i:%s'
        );
    "
)"

if [[ -z "${RECOVERY_TARGET}" ]]; then
    echo "[ERROR] Unable to format recovery-target timestamp"
    exit 1
fi

echo "[OK] Recovery target established"
echo "[INFO] Marker epoch          : ${MARKER_EPOCH}"
echo "[INFO] Recovery target epoch : ${RECOVERY_TARGET_EPOCH}"
echo "[INFO] Recovery target       : ${RECOVERY_TARGET}"

###############################################################################
# STEP 7 — POST-MARKER ACTIVITY (STRICTLY AFTER THE RECOVERY TARGET)
###############################################################################

echo
echo "[STEP 7] Insert post-marker activity — order 10000"
echo

# Same reasoning as step 6, one boundary further on: order 10000 must
# commit strictly after RECOVERY_TARGET_EPOCH, not merely after the
# marker. Waiting here (rather than inserting immediately) is what
# guarantees marker < recovery_target < post-marker instead of leaving it
# to chance.
BOUNDARY_ELAPSED=0
POST_WAIT_EPOCH=""

while [[ "${BOUNDARY_ELAPSED}" -lt 30 ]]; do

    POST_WAIT_EPOCH="$(server_epoch)"

    if [[ "${POST_WAIT_EPOCH}" =~ ^[0-9]+$ ]] &&
       (( POST_WAIT_EPOCH > RECOVERY_TARGET_EPOCH )); then
        break
    fi

    sleep 1
    BOUNDARY_ELAPSED=$((BOUNDARY_ELAPSED + 1))
done

if ! [[ "${POST_WAIT_EPOCH}" =~ ^[0-9]+$ ]] ||
   (( POST_WAIT_EPOCH <= RECOVERY_TARGET_EPOCH )); then

    echo "[ERROR] Could not establish a timestamp after the recovery target"
    exit 1
fi

mysql_database_exec "
DELETE FROM customer_orders
WHERE order_id=10000;
"

run_sql_file "${ASSESSMENT_DIR}/post_pitr.sql"

POST_MARKER_PRESENT="$(
    mysql_database_exec "
        SELECT COUNT(*)
        FROM customer_orders
        WHERE order_id=10000;
    "
)"

if [[ "${POST_MARKER_PRESENT}" != "1" ]]; then
    echo "[ERROR] Post-marker order 10000 was not created"
    exit 1
fi

POST_MARKER_TIMESTAMP="$(
    mysql_database_exec "
        SELECT DATE_FORMAT(
            created_at,
            '%Y-%m-%d %H:%i:%s'
        )
        FROM customer_orders
        WHERE order_id=10000;
    "
)"

POST_MARKER_EPOCH="$(
    mysql_database_exec "
        SELECT UNIX_TIMESTAMP(created_at)
        FROM customer_orders
        WHERE order_id=10000;
    "
)"

if [[ -z "${POST_MARKER_TIMESTAMP}" || -z "${POST_MARKER_EPOCH}" ]]; then
    echo "[ERROR] Unable to determine post-marker timestamp"
    exit 1
fi

echo "[OK] Order 10000 inserted"
echo "[INFO] Post-marker timestamp : ${POST_MARKER_TIMESTAMP}"
echo "[INFO] Post-marker epoch     : ${POST_MARKER_EPOCH}"

if ! [[ "${POST_MARKER_EPOCH}" =~ ^[0-9]+$ ]] ||
   (( POST_MARKER_EPOCH <= RECOVERY_TARGET_EPOCH )); then

    echo "[ERROR] Post-marker transaction does not occur after the recovery target"
    echo "[ERROR] PITR boundary validation failed"
    exit 1
fi

if ! (( MARKER_EPOCH < RECOVERY_TARGET_EPOCH )) ||
   ! (( RECOVERY_TARGET_EPOCH < POST_MARKER_EPOCH )); then

    echo "[ERROR] PITR boundary invariant violated"
    echo "[ERROR] Required: marker < recovery_target < post-marker"
    echo "[INFO] marker=${MARKER_EPOCH} recovery_target=${RECOVERY_TARGET_EPOCH} post_marker=${POST_MARKER_EPOCH}"
    exit 1
fi

echo "[OK] PITR boundary verified: marker < recovery_target < post-marker"
echo "[INFO] ${MARKER_EPOCH} < ${RECOVERY_TARGET_EPOCH} < ${POST_MARKER_EPOCH}"

###############################################################################
# STEP 8 — ALLOW BINLOG ARCHIVAL
###############################################################################

echo
echo "[STEP 8] Allow PITR binlog collector to archive activity"
echo

if ! wait_for_pitr_collector 180; then
    echo "[ERROR] PITR collector unavailable before archive settlement"
    exit 1
fi

PITR_POD="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "app.kubernetes.io/instance=${CLUSTER_NAME},app.kubernetes.io/component=pitr" \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

echo "[INFO] PITR collector : ${PITR_POD:-unknown}"
echo "[INFO] Archive wait    : ${ARCHIVE_WAIT_SECONDS}s"

sleep "${ARCHIVE_WAIT_SECONDS}"

echo "[OK] Binlog archive settlement interval completed"

###############################################################################
# STEP 9 — REAL PITR RESTORE
###############################################################################

echo
echo "[STEP 9] Real operator-native PITR restore"
echo
echo "[WARN] Restore operates in-place against ${CLUSTER_NAME}."
echo "[WARN] PXC, HAProxy and PITR pods may be reconciled by the operator."
echo

RESTORE_NAME="pitr-demo-restore-$(date +%s)"

cat <<EOF_RESTORE | kubectl apply -f -
apiVersion: pxc.percona.com/v1
kind: PerconaXtraDBClusterRestore
metadata:
  name: ${RESTORE_NAME}
  namespace: ${NAMESPACE}
spec:
  pxcCluster: ${CLUSTER_NAME}
  backupName: ${BACKUP_NAME}
  pitr:
    type: date
    date: "${RECOVERY_TARGET}"
    backupSource:
      storageName: ${STORAGE_NAME}
EOF_RESTORE

RESTORE_ELAPSED=0
RESTORE_STATE=""

while [[ "${RESTORE_ELAPSED}" -lt "${RESTORE_TIMEOUT}" ]]; do

    RESTORE_STATE="$(
        kubectl get perconaxtradbclusterrestore \
            "${RESTORE_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.status.state}' \
            2>/dev/null || true
    )"

    echo "[INFO] Restore state: ${RESTORE_STATE:-pending}"

    # dbplat-pitr-progress: while change logs are replayed the job prints "N out of M
    # remaining". Keep waiting while N goes down; give up only after 5 min without
    # progress or at MYSQL_RESTORE_MAX (default 3 h).
    if [[ "${RESTORE_STATE}" == "Point-in-time recovering" ]]; then
        PITR_LEFT="$(kubectl logs -n "${NAMESPACE}" -l "job-name=pitr-job-${RESTORE_NAME}-${CLUSTER_NAME}" --tail=50 2>/dev/null | grep -oE '[0-9]+ out of [0-9]+ remaining' | tail -1 || true)"
        if [[ -n "${PITR_LEFT}" ]]; then
            PITR_N="${PITR_LEFT%% *}"
            PITR_TOTAL="$(awk '{print $4}' <<< "${PITR_LEFT}")"
            if [[ "${PITR_N}" != "${PITR_LAST_N:-}" ]]; then
                PITR_LAST_N="${PITR_N}"; PITR_MOVED_AT="${RESTORE_ELAPSED}"
                echo "[INFO] Replaying change logs: $((PITR_TOTAL - PITR_N)) of ${PITR_TOTAL} files done"
            fi
            if (( RESTORE_ELAPSED + 10 >= RESTORE_TIMEOUT )) &&
               (( RESTORE_ELAPSED - ${PITR_MOVED_AT:-0} < 300 )) &&
               (( RESTORE_TIMEOUT < ${MYSQL_RESTORE_MAX:-10800} )); then
                RESTORE_TIMEOUT=$((RESTORE_TIMEOUT + 300))
                echo "[INFO] Still replaying (${PITR_N} files left) -- waiting up to $((RESTORE_TIMEOUT / 60)) min"
            fi
        fi
    fi

    case "${RESTORE_STATE}" in

        Succeeded)
            break
            ;;

        Failed)
            echo "[ERROR] Restore failed"

            kubectl describe perconaxtradbclusterrestore \
                "${RESTORE_NAME}" \
                -n "${NAMESPACE}" || true

            kubectl get pods \
                -n "${NAMESPACE}" \
                -o wide || true

            exit 1
            ;;

    esac

    sleep 5
    RESTORE_ELAPSED=$((RESTORE_ELAPSED + 5))
done

if [[ "${RESTORE_STATE}" != "Succeeded" ]]; then
    echo "[ERROR] Restore did not complete within ${RESTORE_TIMEOUT} seconds"
    echo "[INFO] Last state: ${RESTORE_STATE:-unknown}"

    kubectl describe perconaxtradbclusterrestore \
        "${RESTORE_NAME}" \
        -n "${NAMESPACE}" || true

    kubectl get pods \
        -n "${NAMESPACE}" \
        -o wide || true

    exit 1
fi

echo "[OK] Restore completed: ${RESTORE_NAME}"

###############################################################################
# STEP 10 — WAIT FOR COMPLETE PXC/GALERA RECOVERY
###############################################################################

echo
echo "[STEP 10] Wait for complete Galera convergence"
echo

#
# Operator-native restore can deliberately remove/recreate HAProxy, PITR and
# PXC resources. Do not fail merely because pod identities changed.
#
# The authoritative recovery gate is:
#
#   PXC CR state       == ready
#   PXC component      == ready
#   PXC ready members  == desired members
#   MySQL connection   == successful
#

if ! wait_for_cluster_ready "${CLUSTER_READY_TIMEOUT}"; then
    echo "[ERROR] Galera cluster did not fully recover after PITR"

    kubectl get pxc "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" || true

    kubectl get pods \
        -n "${NAMESPACE}" \
        -o wide || true

    exit 1
fi

if ! wait_for_mysql "${MYSQL_READY_TIMEOUT}"; then
    echo "[ERROR] MySQL unavailable after PITR"
    exit 1
fi

echo "[OK] Galera cluster fully resynced and ready"

echo
echo "[INFO] Post-restore cluster resources:"
kubectl get pods -n "${NAMESPACE}" -o wide || true

###############################################################################
# STEP 11 — VALIDATION + SCORECARD
###############################################################################

echo
echo "[STEP 11] Validate recovered customer orders"
echo

PRIMARY_POD="$(get_primary)"

if [[ -z "${PRIMARY_POD}" ]]; then
    echo "[ERROR] Unable to select PXC member for validation"
    exit 1
fi

echo "[INFO] Validation pod: ${PRIMARY_POD}"
echo

FAILED=0
SCOREBOARD_ROWS=()

validate_order() {
    local ORDER_ID="$1"
    local EXPECTED="$2"
    local COUNT
    local ACTUAL
    local STATUS

    COUNT="$(
        mysql_database_exec "
            SELECT COUNT(*)
            FROM customer_orders
            WHERE order_id=${ORDER_ID};
        "
    )"

    if [[ "${COUNT}" -gt 0 ]]; then
        ACTUAL="Present"
    else
        ACTUAL="Absent"
    fi

    if [[ "${ACTUAL}" == "${EXPECTED}" ]]; then
        STATUS="PASS"
    else
        STATUS="FAIL"
        FAILED=$((FAILED + 1))
    fi

    SCOREBOARD_ROWS+=("$(printf "%-8s %-10s %-10s %s" "${ORDER_ID}" "${EXPECTED}" "${ACTUAL}" "${STATUS}")")
}

validate_order 5001 Present
validate_order 5002 Present
validate_order 5003 Present
validate_order 9999 Present
validate_order 10000 Absent

if [[ "${FAILED}" -eq 0 ]]; then
    ASSESSMENT_RESULT="PASS"
else
    ASSESSMENT_RESULT="FAIL"
fi

print_scorecard() {
    echo
    echo "=================================================="
    echo " CUSTOMER ORDER PITR SCORECARD"
    echo "=================================================="
    echo
    echo "Platform   : MySQL (PXC)"
    echo "Assessment : customer-order-assessment"
    echo

    printf "%-8s %-10s %-10s %s\n" "Order" "Expected" "Actual" "Status"
    printf "%-8s %-10s %-10s %s\n" "-----" "--------" "------" "------"

    local ROW
    for ROW in "${SCOREBOARD_ROWS[@]}"; do
        echo "${ROW}"
    done

    echo
    echo "=================================================="
    echo
}

###############################################################################
# STEP 12 — EVIDENCE
###############################################################################

echo "[STEP 12] Write assessment evidence"
echo

EVIDENCE_FILE="${EVIDENCE_DIR}/assessment_$(date +%Y%m%d_%H%M%S)_result.txt"

ASSESSMENT_END_UTC="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
{
    echo "=================================================="
    echo " MYSQL PXC KUBERNETES PITR ASSESSMENT"
    echo "=================================================="
    echo
    echo "Platform             : mysql"
    echo "Scope                : ${EVIDENCE_SCOPE}"
    echo "Assessment           : customer-order-assessment"
    echo "Result               : ${ASSESSMENT_RESULT}"
    echo "Start                : ${ASSESSMENT_START_UTC}"
    echo "Timestamp            : ${ASSESSMENT_END_UTC}"
    echo
    echo "Cluster              : ${CLUSTER_NAME}"
    echo "Namespace            : ${NAMESPACE}"
    echo "Storage              : ${STORAGE_NAME}"
    echo
    echo "Backup               : ${BACKUP_NAME}"
    echo "Restore              : ${RESTORE_NAME}"
    echo
    echo "Marker order         : 9999"
    echo "Marker timestamp     : ${MARKER_TIMESTAMP}"
    echo "Marker epoch         : ${MARKER_EPOCH}"
    echo
    echo "Recovery target      : ${RECOVERY_TARGET}"
    echo "Recovery target epoch: ${RECOVERY_TARGET_EPOCH}"
    echo
    echo "Post-PITR order      : 10000"
    echo "Post timestamp       : ${POST_MARKER_TIMESTAMP}"
    echo "Post epoch           : ${POST_MARKER_EPOCH}"
    echo
    echo "Boundary proof       : ${MARKER_EPOCH} < ${RECOVERY_TARGET_EPOCH} < ${POST_MARKER_EPOCH}"
    echo
    print_scorecard
} > "${EVIDENCE_FILE}"

cat "${EVIDENCE_FILE}" > /dev/null

echo "[INFO] Evidence written: ${EVIDENCE_FILE}"
echo "[INFO] Execution log   : ${LOG_FILE}"

###############################################################################
# STEP 13 — CLEANUP (moved earlier, before final result display)
###############################################################################
# FIX (this session): confirmed real bug -- the comment on the final
# print_scorecard call below claims it's placed there deliberately to
# be "the genuinely last thing printed, after both final banners", but
# STEP 13's cleanup (which prints its own output: job.batch ...
# deleted, etc.) ran AFTER that supposedly-final call, contradicting
# the script's own stated intent. Confirmed live: a real, complete PASS
# run showed cleanup output and the async execution's own audit-log
# footer appearing after the scorecard, not the scorecard genuinely
# last. Moved here, before the final banners, so the scorecard is
# actually the last visible thing in the Activity log on a PASS run.
#
# Only reached on a genuine PASS -- every failure path above exits
# early via its own "exit 1", so a failed run's job pods stay in place
# for debugging rather than getting swept up here. Non-fatal: a
# cleanup problem shouldn't turn an already-successful assessment into
# a reported failure.
if [[ "${ASSESSMENT_RESULT}" == "PASS" ]]; then
    echo
    echo "[STEP 13] Clean up completed backup/PITR/restore job pods"
    echo

    CLEANUP_SCRIPT="${ROOT_DIR}/db-platform/mysql/pitr/kubernetes/rm_old_pitr_pods.sh"

    if [[ -f "${CLEANUP_SCRIPT}" ]]; then
        bash "${CLEANUP_SCRIPT}" || echo "[WARN] Cleanup script failed -- leftover job pods may remain."
    else
        echo "[WARN] Cleanup script not found: ${CLEANUP_SCRIPT}"
    fi
fi

###############################################################################
# FINAL RESULT
###############################################################################

echo
echo "=================================================="
echo " ASSESSMENT RESULT : ${ASSESSMENT_RESULT}"
echo "=================================================="
echo
echo "=================================================="
echo " MYSQL KUBERNETES PITR ASSESSMENT COMPLETE"
echo "=================================================="
echo

# The scorecard is already embedded in the evidence file above (written
# silently, no console output from that block) -- calling it again here,
# live to the console, makes it the genuinely last thing printed, after
# both final banners AND after cleanup (moved above, this session) --
# instead of appearing early via the old "cat ${EVIDENCE_FILE}" line
# that used to sit right after STEP 12 and dump the whole file --
# scorecard included -- before either banner had even printed yet.
print_scorecard

if [[ "${ASSESSMENT_RESULT}" != "PASS" ]]; then
    exit 1
fi

exit 0
