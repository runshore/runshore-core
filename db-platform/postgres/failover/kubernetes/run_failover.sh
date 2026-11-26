#!/usr/bin/env bash

set -Eeuo pipefail

# dbplat-clean-start: every test starts from the same clean state -- unfinished restores,
# clones, replication replicas, older runs and the workload of postgres are stopped first
# (scripts/runtime/stop_inflight.sh). Nested runs skip it; the caller is never stopped.
if [[ -z "${DBPLAT_CLEAN_START:-}" ]]; then
    export DBPLAT_CLEAN_START=1
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/scripts/runtime/stop_inflight.sh" --db postgres --caller $$ --keep-workload || true   # dbplat-keep-workload: runs under load
fi

###############################################################################
# PostgreSQL CloudNativePG Kubernetes — HA / Failover Test
#
# Purpose:
#   Prove that a three-instance CloudNativePG PostgreSQL cluster survives
#   primary-instance failure through automatic promotion of a standby.
#
# This is HA, not PITR/DR:
#   - no backup restore
#   - no clone
#   - live primary deliberately failed
#   - CNPG promotes an existing standby
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"

NAMESPACE="${POSTGRES_NAMESPACE}"
CLUSTER_NAME="${POSTGRES_CLUSTER_NAME}"
DATABASE="${POSTGRES_DATABASE}"
APP_SECRET="${POSTGRES_APP_SECRET}"

RUNTIME_ROOT="${RUNTIME_ROOT:-${ROOT_DIR}/runtime}"
HA_RUNTIME_ROOT="${RUNTIME_ROOT}/failover/postgres/kubernetes"
TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
EVIDENCE_DIR="${HA_RUNTIME_ROOT}/failover_${TIMESTAMP}"
EVIDENCE_FILE="${EVIDENCE_DIR}/result.txt"

FAILOVER_TIMEOUT_SECONDS="${FAILOVER_TIMEOUT_SECONDS:-300}"
RECOVERY_TIMEOUT_SECONDS="${RECOVERY_TIMEOUT_SECONDS:-420}"

mkdir -p "${EVIDENCE_DIR}"

log() {
    echo "$*" | tee -a "${EVIDENCE_FILE}"
}

fail() {
    echo "[ERROR] $*" >&2
    # dbplat-failover-evidence: the reason and what the cluster did, in this run's own log
    bash "${ROOT_DIR}/platform/lib/failover_evidence.sh" postgres "${NAMESPACE}" "${CLUSTER_NAME}" 2>&1 | tee -a "${EVIDENCE_FILE}" || true
    log "[FAIL] $*"
    log " POSTGRESQL CNPG KUBERNETES — HA TEST FAILED"
    exit 1
}

get_primary() {
    kubectl get cluster.postgresql.cnpg.io \
        "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.status.currentPrimary}'
}

get_primary_uid() {
    kubectl get pod "$1" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.metadata.uid}'
}

get_ready_instances() {
    kubectl get cluster.postgresql.cnpg.io \
        "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.status.readyInstances}'
}

get_spec_instances() {
    kubectl get cluster.postgresql.cnpg.io \
        "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.spec.instances}'
}

get_phase() {
    kubectl get cluster.postgresql.cnpg.io \
        "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.status.phase}'
}

primary_ready() {
    local pod="$1"

    [[ -n "${pod}" ]] || return 1

    [[ "$(
        kubectl get pod "${pod}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}'
    )" == "True" ]]
}

psql_on_primary() {
    local pod="$1"
    local sql="$2"
    local username
    local password

    username="$(
        kubectl get secret "${APP_SECRET}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.data.username}' |
        base64 --decode
    )"

    password="$(
        kubectl get secret "${APP_SECRET}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.data.password}' |
        base64 --decode
    )"

    [[ -n "${username}" ]] ||
        fail "Application Secret contains no username"

    [[ -n "${password}" ]] ||
        fail "Application Secret contains no password"

    kubectl exec \
        -n "${NAMESPACE}" \
        "${pod}" \
        -c postgres \
        -- env PGPASSWORD="${password}" \
            psql \
            -h 127.0.0.1 \
            -U "${username}" \
            -d "${DATABASE}" \
            -tAc "${sql}"
}

capture_state() {
    log ""
    log "----- CNPG Cluster -----"

    kubectl get cluster.postgresql.cnpg.io \
        "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o wide |
        tee -a "${EVIDENCE_FILE}"

    log ""
    log "----- PostgreSQL Pods -----"

    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "cnpg.io/cluster=${CLUSTER_NAME}" \
        -o wide |
        tee -a "${EVIDENCE_FILE}"

    log ""
    log "----- CNPG Current Primary -----"

    kubectl get cluster.postgresql.cnpg.io \
        "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.status.currentPrimary}{"\n"}' |
        tee -a "${EVIDENCE_FILE}"
}

command -v kubectl >/dev/null 2>&1 ||
    fail "kubectl is unavailable"

kubectl get --raw='/readyz' --request-timeout=10s >/dev/null ||
    fail "Kubernetes API is not ready"

kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1 ||
    fail "PostgreSQL namespace does not exist: ${NAMESPACE}"

kubectl get cluster.postgresql.cnpg.io \
    "${CLUSTER_NAME}" \
    -n "${NAMESPACE}" >/dev/null 2>&1 ||
    fail "CNPG cluster does not exist: ${CLUSTER_NAME}"

log ""
log "=================================================="
log " POSTGRESQL CNPG KUBERNETES — HA / FAILOVER TEST"
log "=================================================="
log ""
log "Namespace : ${NAMESPACE}"
log "Cluster   : ${CLUSTER_NAME}"
log "Database  : ${DATABASE}"
log ""

###############################################################################
# STEP 1 — Verify HA topology
###############################################################################

log "[STEP 1] Verify three-instance CNPG HA topology"

SPEC_INSTANCES="$(get_spec_instances)"
READY_INSTANCES="$(get_ready_instances)"
CLUSTER_PHASE="$(get_phase)"
INITIAL_PRIMARY="$(get_primary)"

log "[INFO] Requested instances : ${SPEC_INSTANCES}"
log "[INFO] Ready instances     : ${READY_INSTANCES}"
log "[INFO] Cluster phase       : ${CLUSTER_PHASE}"
log "[INFO] Current primary     : ${INITIAL_PRIMARY}"

[[ "${SPEC_INSTANCES}" == "3" ]] ||
    fail "HA requires 3 CNPG instances; cluster declares ${SPEC_INSTANCES}"

[[ "${READY_INSTANCES}" == "3" ]] ||
    fail "HA requires all 3 instances Ready before failure; found ${READY_INSTANCES}"

[[ -n "${INITIAL_PRIMARY}" ]] ||
    fail "CNPG did not report a current primary"

primary_ready "${INITIAL_PRIMARY}" ||
    fail "Initial primary '${INITIAL_PRIMARY}' is not Ready"

INITIAL_PRIMARY_UID="$(get_primary_uid "${INITIAL_PRIMARY}")"

[[ -n "${INITIAL_PRIMARY_UID}" ]] ||
    fail "Unable to resolve initial primary UID"

log "[OK] Three-instance CNPG cluster is healthy"
log "[OK] Initial primary: ${INITIAL_PRIMARY}"
log "[OK] Initial primary UID: ${INITIAL_PRIMARY_UID}"

###############################################################################
# STEP 2 — Verify connectivity before failure
###############################################################################

log ""
log "[STEP 2] Verify PostgreSQL connectivity before primary failure"

BEFORE_RESULT="$(
    psql_on_primary "${INITIAL_PRIMARY}" "SELECT 1;"
)"
BEFORE_RESULT="$(echo "${BEFORE_RESULT}" | xargs)"

[[ "${BEFORE_RESULT}" == "1" ]] ||
    fail "Pre-failure PostgreSQL connectivity check failed"

log "[OK] PostgreSQL connectivity verified before failure"

###############################################################################
# STEP 3 — Capture pre-failure state
###############################################################################

log ""
log "[STEP 3] Capture pre-failure HA state"

capture_state

###############################################################################
# STEP 4 — Inject primary failure
###############################################################################

log ""
log "[STEP 4] Simulate primary instance failure"

log "[INFO] Failure target: ${INITIAL_PRIMARY}"
log "[INFO] Failure target UID: ${INITIAL_PRIMARY_UID}"

kubectl delete pod \
    "${INITIAL_PRIMARY}" \
    -n "${NAMESPACE}" \
    --grace-period=0 \
    --force \
    --wait=false

log "[OK] Primary failure injected"

###############################################################################
# STEP 5 — Verify automatic promotion
###############################################################################

log ""
log "[STEP 5] Wait for CNPG automatic primary promotion"

DEADLINE=$((SECONDS + FAILOVER_TIMEOUT_SECONDS))
NEW_PRIMARY=""
PROMOTION_VERIFIED=false

while (( SECONDS < DEADLINE )); do

    CURRENT_PRIMARY="$(get_primary 2>/dev/null || true)"

    if [[ -n "${CURRENT_PRIMARY}" &&
          "${CURRENT_PRIMARY}" != "${INITIAL_PRIMARY}" ]]; then

        if primary_ready "${CURRENT_PRIMARY}"; then
            NEW_PRIMARY="${CURRENT_PRIMARY}"
            PROMOTION_VERIFIED=true

            log "[OK] CNPG promoted a surviving instance"
            log "[INFO] Previous primary: ${INITIAL_PRIMARY}"
            log "[INFO] New primary     : ${NEW_PRIMARY}"

            break
        fi
    fi

    sleep 5
done

[[ "${PROMOTION_VERIFIED}" == true ]] ||
    fail "CNPG did not promote a new primary within ${FAILOVER_TIMEOUT_SECONDS}s"

NEW_PRIMARY_UID="$(get_primary_uid "${NEW_PRIMARY}")"

[[ -n "${NEW_PRIMARY_UID}" ]] ||
    fail "Unable to resolve promoted primary UID"

log "[OK] Promoted primary is Ready"
log "[INFO] Promoted primary UID: ${NEW_PRIMARY_UID}"

###############################################################################
# STEP 6 — Verify database availability after promotion
###############################################################################

log ""
log "[STEP 6] Verify PostgreSQL availability after promotion"

DEADLINE=$((SECONDS + RECOVERY_TIMEOUT_SECONDS))
CONNECTIVITY_VERIFIED=false

while (( SECONDS < DEADLINE )); do

    AFTER_RESULT="$(
        psql_on_primary "${NEW_PRIMARY}" "SELECT 1;" 2>/dev/null || true
    )"

    AFTER_RESULT="$(echo "${AFTER_RESULT}" | xargs)"

    if [[ "${AFTER_RESULT}" == "1" ]]; then
        CONNECTIVITY_VERIFIED=true
        break
    fi

    sleep 5
done

[[ "${CONNECTIVITY_VERIFIED}" == true ]] ||
    fail "PostgreSQL connectivity did not recover within ${RECOVERY_TIMEOUT_SECONDS}s"

log "[OK] PostgreSQL connectivity verified on promoted primary"

###############################################################################
# STEP 7 — Verify cluster returns to three instances
###############################################################################

log ""
log "[STEP 7] Verify CNPG cluster recovery"

DEADLINE=$((SECONDS + RECOVERY_TIMEOUT_SECONDS))
RECOVERY_VERIFIED=false

while (( SECONDS < DEADLINE )); do

    READY_INSTANCES="$(get_ready_instances 2>/dev/null || true)"
    CURRENT_PRIMARY="$(get_primary 2>/dev/null || true)"

    if [[ "${READY_INSTANCES}" == "3" &&
          "${CURRENT_PRIMARY}" == "${NEW_PRIMARY}" ]] &&
       primary_ready "${NEW_PRIMARY}"; then

        RECOVERY_VERIFIED=true
        break
    fi

    sleep 5
done

[[ "${RECOVERY_VERIFIED}" == true ]] ||
    fail "CNPG did not recover to three Ready instances within ${RECOVERY_TIMEOUT_SECONDS}s"

log "[OK] CNPG returned to three Ready instances"
log "[OK] Promoted primary remains Ready"

###############################################################################
# STEP 8 — Final validation
###############################################################################

log ""
log "[STEP 8] Final HA validation"

FINAL_PHASE="$(get_phase)"
FINAL_READY="$(get_ready_instances)"
FINAL_PRIMARY="$(get_primary)"

[[ "${FINAL_READY}" == "3" ]] ||
    fail "Final ready instance count is ${FINAL_READY}; expected 3"

[[ "${FINAL_PRIMARY}" == "${NEW_PRIMARY}" ]] ||
    fail "Final primary '${FINAL_PRIMARY}' does not match promoted primary '${NEW_PRIMARY}'"

primary_ready "${FINAL_PRIMARY}" ||
    fail "Final primary '${FINAL_PRIMARY}' is not Ready"

log "[OK] Final CNPG phase: ${FINAL_PHASE}"
log "[OK] Final ready instances: ${FINAL_READY}"
log "[OK] Final primary: ${FINAL_PRIMARY}"

###############################################################################
# STEP 9 — Evidence
###############################################################################

log ""
log "[STEP 9] Capture final Kubernetes state"

capture_state

log ""
log "=================================================="
log " POSTGRESQL CNPG KUBERNETES — HA TEST PASSED"
log "=================================================="
log ""
log "Failure target       : ${INITIAL_PRIMARY}"
log "Failure target UID   : ${INITIAL_PRIMARY_UID}"
log "Promoted primary     : ${NEW_PRIMARY}"
log "Promoted primary UID : ${NEW_PRIMARY_UID}"
log "Final instances      : ${FINAL_READY}"
log "Final phase          : ${FINAL_PHASE}"
log "Recovery             : automatic CNPG promotion"
log "Connectivity         : verified before and after failure"
log "Evidence             : ${EVIDENCE_FILE}"
