#!/usr/bin/env bash

set -Eeuo pipefail

# dbplat-clean-start: every test starts from the same clean state -- unfinished restores,
# clones, replication replicas, older runs and the workload of mysql are stopped first
# (scripts/runtime/stop_inflight.sh). Nested runs skip it; the caller is never stopped.
if [[ -z "${DBPLAT_CLEAN_START:-}" ]]; then
    export DBPLAT_CLEAN_START=1
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/scripts/runtime/stop_inflight.sh" --db mysql --caller $$ --keep-workload || true   # dbplat-keep-workload: runs under load
fi

###############################################################################
# MySQL PXC Kubernetes — HA / Failover Test
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/mysql.env"

ASSESSMENT_RUNTIME_ROOT="${RUNTIME_ROOT}/assessments/mysql/kubernetes"
ASSESSMENT_STATE_FILE="${ASSESSMENT_RUNTIME_ROOT}/assessment.env"

# Nothing else in the platform runs prepare_assessment.sh, so prepare the
# state here when it is missing (same checks, same state file).
if [[ ! -f "${ASSESSMENT_STATE_FILE}" ]]; then
    echo "[INFO] Assessment state not prepared yet -- preparing it now (prepare_assessment.sh)"
    bash "${ROOT_DIR}/db-platform/mysql/assessment/kubernetes/prepare_assessment.sh" || {
        echo "[ERROR] Could not prepare the MySQL assessment state (see above)." >&2
        echo "[INFO] The failover test checks that the assessment orders survive:" >&2
        echo "[INFO] press ASSESSMENT START first, then HA TEST -> FAILOVER." >&2
        exit 1
    }
    [[ -f "${ASSESSMENT_STATE_FILE}" ]] || { echo "[ERROR] prepare_assessment.sh wrote no state: ${ASSESSMENT_STATE_FILE}" >&2; exit 1; }
fi

source "${ASSESSMENT_STATE_FILE}"

: "${MYSQL_NAMESPACE:?MYSQL_NAMESPACE missing from assessment state}"
: "${PXC_NAME:?PXC_NAME missing from assessment state}"
: "${PXC_SECRET:?PXC_SECRET missing from assessment state}"
: "${MYSQL_ASSESSMENT_DATABASE:?MYSQL_ASSESSMENT_DATABASE missing from assessment state}"

NAMESPACE="${MYSQL_NAMESPACE}"
CLUSTER_NAME="${PXC_NAME}"
DATABASE="${MYSQL_ASSESSMENT_DATABASE}"

FAILOVER_RUNTIME_ROOT="${RUNTIME_ROOT}/failover/mysql/kubernetes"
TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
EVIDENCE_DIR="${FAILOVER_RUNTIME_ROOT}/failover_${TIMESTAMP}"
EVIDENCE_FILE="${EVIDENCE_DIR}/result.txt"

FAILOVER_TIMEOUT_SECONDS="${FAILOVER_TIMEOUT_SECONDS:-300}"
RECOVERY_TIMEOUT_SECONDS="${RECOVERY_TIMEOUT_SECONDS:-420}"

mkdir -p "${EVIDENCE_DIR}"

FAILURE_TRIGGERED=false

fail() {
    echo "[ERROR] $*" >&2
    unset ROOT_PASSWORD 2>/dev/null || true
    # dbplat-failover-evidence: the reason and what the cluster did, in this run's own log
    bash "${ROOT_DIR}/platform/lib/failover_evidence.sh" mysql "${NAMESPACE}" "${CLUSTER_NAME}" 2>&1 | tee -a "${EVIDENCE_FILE}" || true
    log "[FAIL] $*"
    log " MYSQL PXC KUBERNETES — FAILOVER TEST FAILED"
    exit 1
}

log() {
    echo "$*" | tee -a "${EVIDENCE_FILE}"
}

command -v kubectl >/dev/null 2>&1 ||
    fail "kubectl unavailable"

kubectl get --raw='/readyz' --request-timeout=10s >/dev/null ||
    fail "Kubernetes API is not ready"

kubectl get namespace "${NAMESPACE}" >/dev/null ||
    fail "Namespace does not exist: ${NAMESPACE}"

kubectl get pxc "${CLUSTER_NAME}" -n "${NAMESPACE}" >/dev/null ||
    fail "PXC cluster does not exist: ${CLUSTER_NAME}"

log ""
log "=================================================="
log " MYSQL PXC KUBERNETES — FAILOVER TEST"
log "=================================================="
log ""
log "Namespace : ${NAMESPACE}"
log "Cluster   : ${CLUSTER_NAME}"
log "Database  : ${DATABASE}"
log ""

log "[STEP 1] Load PXC administrative credential"

ROOT_PASSWORD="$(
    kubectl get secret \
        "${PXC_SECRET}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.data.root}' |
    base64 --decode
)"

[[ -n "${ROOT_PASSWORD}" ]] ||
    fail "Unable to retrieve PXC root credential"

log "[OK] PXC administrative credential available"

mysql_exec() {
    local pod="$1"
    local sql="$2"

    kubectl exec \
        -n "${NAMESPACE}" \
        "${pod}" -- \
        env MYSQL_PWD="${ROOT_PASSWORD}" \
        mysql \
            "-u${MYSQL_USER:-root}" \
            --protocol=socket \
            -Nse \
            "${sql}"
}

get_pxc_pods() {
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "app.kubernetes.io/component=pxc,app.kubernetes.io/instance=${CLUSTER_NAME}" \
        --field-selector=status.phase=Running \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' |
        sed '/^$/d' |
        sort
}

###############################################################################
# IMPORTANT:
# A PXC pod is "ready" only when Kubernetes reports the entire Pod
# Ready=True. Do not inspect containerStatuses[0].ready because a pod such
# as 2/3 Running could otherwise be counted as ready.
###############################################################################

get_pxc_ready_pods() {
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "app.kubernetes.io/component=pxc,app.kubernetes.io/instance=${CLUSTER_NAME}" \
        --field-selector=status.phase=Running \
        -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' |
        awk '$2 == "True" {print $1}' |
        sort
}

pod_count() {
    printf '%s\n' "$1" |
        sed '/^$/d' |
        wc -l |
        tr -d ' '
}

get_pod_uid() {
    kubectl get pod "$1" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.metadata.uid}'
}

capture_wsrep() {
    local pod="$1"

    log "----- wsrep state: ${pod} -----"

    mysql_exec "${pod}" "
        SHOW STATUS WHERE Variable_name IN (
            'wsrep_cluster_status',
            'wsrep_cluster_size',
            'wsrep_local_state_comment',
            'wsrep_ready',
            'wsrep_connected'
        );
    " | tee -a "${EVIDENCE_FILE}"
}

get_wsrep_value() {
    local pod="$1"
    local variable="$2"

    mysql_exec "${pod}" \
        "SHOW STATUS LIKE '${variable}';" |
        awk '{print $2}'
}

wsrep_healthy() {
    local pod="$1"
    local expected_size="${2:-}"

    local cluster_status
    local cluster_size
    local local_state
    local ready
    local connected

    cluster_status="$(get_wsrep_value "${pod}" "wsrep_cluster_status" 2>/dev/null || true)"
    cluster_size="$(get_wsrep_value "${pod}" "wsrep_cluster_size" 2>/dev/null || true)"
    local_state="$(get_wsrep_value "${pod}" "wsrep_local_state_comment" 2>/dev/null || true)"
    ready="$(get_wsrep_value "${pod}" "wsrep_ready" 2>/dev/null || true)"
    connected="$(get_wsrep_value "${pod}" "wsrep_connected" 2>/dev/null || true)"

    [[ "${cluster_status}" == "Primary" ]] || return 1
    [[ "${local_state}" == "Synced" ]] || return 1
    [[ "${ready}" == "ON" ]] || return 1
    [[ "${connected}" == "ON" ]] || return 1

    if [[ -n "${expected_size}" ]]; then
        [[ "${cluster_size}" == "${expected_size}" ]] || return 1
    fi

    return 0
}

# Idempotent start, same canonical fixture as the PITR test (schema.sql +
# seed.sql): orders 5001-5003, no 9999/10000 -- whatever an earlier test left.
ASSESSMENT_SQL_DIR="${ROOT_DIR}/db-platform/common/assessments/customer-order-assessment/mysql"
converge_assessment_fixture() {
    local pod="$1" f
    log "[INFO] Prepare canonical assessment orders on ${pod} (same fixture as the PITR test)"
    mysql_exec "${pod}" "CREATE DATABASE IF NOT EXISTS \`${DATABASE}\`;" || return 1
    for f in schema.sql seed.sql; do
        [[ -f "${ASSESSMENT_SQL_DIR}/${f}" ]] || { log "[ERROR] missing ${ASSESSMENT_SQL_DIR}/${f}"; return 1; }
        kubectl exec -i -n "${NAMESPACE}" "${pod}" -- \
            env MYSQL_PWD="${ROOT_PASSWORD}" \
            mysql "-u${MYSQL_USER:-root}" --protocol=socket "${DATABASE}" \
            < "${ASSESSMENT_SQL_DIR}/${f}" || return 1
    done
    log "[OK] Assessment orders 5001-5003 prepared"
}

# Orders 5001-5003 must exist; the assessment orders (5001-5003, 9999, 10000)
# seen on the first check (before the failover) must be identical on every
# later check. 9999 may legitimately exist after a PITR test.
ASSESSMENT_ORDERS_BEFORE=""
validate_assessment_data() {
    local pod="$1" orders order_id

    log "[INFO] Validate assessment data on ${pod}"

    orders="$(
        mysql_exec "${pod}" "
            SELECT order_id
            FROM ${DATABASE}.customer_orders
            WHERE order_id IN (5001,5002,5003,9999,10000)
            ORDER BY order_id;
        "
    )" || return 1
    orders="$(printf '%s\n' "${orders}" | awk 'NF {print $1}' | tr '\n' ' ' | sed 's/ $//')"

    for order_id in 5001 5002 5003; do
        grep -qw "${order_id}" <<< "${orders}" || {
            log "[ERROR] ${pod}: baseline order ${order_id} missing (orders: ${orders:-none})"
            return 1
        }
    done

    if [[ -z "${ASSESSMENT_ORDERS_BEFORE}" ]]; then
        ASSESSMENT_ORDERS_BEFORE="${orders}"
        log "[INFO] Assessment orders before failover: ${orders}"
    elif [[ "${orders}" != "${ASSESSMENT_ORDERS_BEFORE}" ]]; then
        log "[ERROR] ${pod}: orders changed -- before: ${ASSESSMENT_ORDERS_BEFORE} / now: ${orders:-none}"
        return 1
    fi

    log "[OK] Assessment data verified on ${pod}"
}

capture_kubernetes_state() {
    log ""
    log "----- PXC resource -----"

    kubectl get pxc \
        "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o wide |
        tee -a "${EVIDENCE_FILE}"

    log ""
    log "----- PXC pods -----"

    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "app.kubernetes.io/component=pxc,app.kubernetes.io/instance=${CLUSTER_NAME}" \
        -o wide |
        tee -a "${EVIDENCE_FILE}"
}

###############################################################################
# STEP 2 — Initial health
###############################################################################

log ""
log "[STEP 2] Validate initial three-member PXC cluster"

INITIAL_PODS="$(get_pxc_ready_pods)"
INITIAL_COUNT="$(pod_count "${INITIAL_PODS}")"

[[ "${INITIAL_COUNT}" == "3" ]] ||
    fail "Expected 3 Kubernetes-Ready PXC members, found ${INITIAL_COUNT}"

log "[INFO] Initial PXC members:"
printf '%s\n' "${INITIAL_PODS}" | tee -a "${EVIDENCE_FILE}"

while read -r pod; do
    [[ -n "${pod}" ]] || continue

    capture_wsrep "${pod}"

    wsrep_healthy "${pod}" "3" ||
        fail "${pod}: initial wsrep state is not Primary/Synced/Ready with cluster size 3"

done <<< "${INITIAL_PODS}"

log "[OK] All three PXC members are Kubernetes-Ready and Primary/Synced/Ready"

###############################################################################
# STEP 3 — Baseline data
###############################################################################

log ""
log "[STEP 3] Validate baseline assessment data"

SOURCE_POD="$(printf '%s\n' "${INITIAL_PODS}" | head -n 1)"

converge_assessment_fixture "${SOURCE_POD}" ||
    fail "Could not prepare the canonical assessment orders on ${SOURCE_POD}"

validate_assessment_data "${SOURCE_POD}" ||
    fail "Baseline assessment contract is not intact"

log "[OK] Baseline assessment contract is intact"

###############################################################################
# STEP 4 — Select failure target and capture identity
###############################################################################

log ""
log "[STEP 4] Select one PXC member for deliberate failure"

FAIL_POD="${SOURCE_POD}"
FAIL_UID="$(get_pod_uid "${FAIL_POD}")"

[[ -n "${FAIL_UID}" ]] ||
    fail "Unable to capture failure target UID"

log "[INFO] Failure target : ${FAIL_POD}"
log "[INFO] Failure UID    : ${FAIL_UID}"

###############################################################################
# STEP 5 — Deliberately fail one member
###############################################################################

log ""
log "[STEP 5] Deliberately remove one PXC member"

kubectl delete pod \
    "${FAIL_POD}" \
    -n "${NAMESPACE}" \
    --wait=false |
    tee -a "${EVIDENCE_FILE}"

FAILURE_TRIGGERED=true

log "[OK] Failure initiated for ${FAIL_POD}"

###############################################################################
# STEP 6 — Verify surviving quorum
###############################################################################

log ""
log "[STEP 6] Verify surviving PXC quorum"

DEADLINE=$((SECONDS + FAILOVER_TIMEOUT_SECONDS))
QUORUM_VERIFIED=false

while (( SECONDS < DEADLINE )); do

    SURVIVORS_VERIFIED=0
    SURVIVOR_FAILURE=false

    while read -r pod; do
        [[ -n "${pod}" ]] || continue
        [[ "${pod}" == "${FAIL_POD}" ]] && continue

        if wsrep_healthy "${pod}"; then
            SURVIVORS_VERIFIED=$((SURVIVORS_VERIFIED + 1))
        else
            SURVIVOR_FAILURE=true
        fi

    done <<< "${INITIAL_PODS}"

    if [[ "${SURVIVORS_VERIFIED}" == "2" &&
          "${SURVIVOR_FAILURE}" == false ]]; then

        QUORUM_VERIFIED=true
        log "[OK] Two original surviving PXC members retain Primary quorum"
        break
    fi

    sleep 5
done

[[ "${QUORUM_VERIFIED}" == true ]] ||
    fail "Surviving PXC quorum was not verified within timeout"

###############################################################################
# STEP 7 — Verify data after failure
###############################################################################

log ""
log "[STEP 7] Verify assessment data after member failure"

while read -r pod; do
    [[ -n "${pod}" ]] || continue
    [[ "${pod}" == "${FAIL_POD}" ]] && continue

    capture_wsrep "${pod}"

    wsrep_healthy "${pod}" ||
        fail "${pod}: surviving wsrep state is unhealthy"

    validate_assessment_data "${pod}" ||
        fail "${pod}: assessment data validation failed after member failure"

done <<< "${INITIAL_PODS}"

log "[OK] Assessment data remains available after member failure"

###############################################################################
# STEP 8 — Wait for automatic recovery
###############################################################################

log ""
log "[STEP 8] Wait for PXC Operator automatic recovery"

DEADLINE=$((SECONDS + RECOVERY_TIMEOUT_SECONDS))
RECOVERY_VERIFIED=false

while (( SECONDS < DEADLINE )); do

    READY_PODS="$(get_pxc_ready_pods || true)"
    READY_COUNT="$(pod_count "${READY_PODS}")"

    if [[ "${READY_COUNT}" == "3" ]]; then

        ALL_SYNCED=true

        while read -r pod; do
            [[ -n "${pod}" ]] || continue

            if ! wsrep_healthy "${pod}" "3"; then
                ALL_SYNCED=false
                break
            fi

        done <<< "${READY_PODS}"

        CURRENT_UID="$(get_pod_uid "${FAIL_POD}" 2>/dev/null || true)"

        if [[ "${ALL_SYNCED}" == true &&
              -n "${CURRENT_UID}" &&
              "${CURRENT_UID}" != "${FAIL_UID}" ]]; then

            RECOVERY_VERIFIED=true

            log "[OK] PXC Operator recreated the failed member"
            log "[INFO] Original UID : ${FAIL_UID}"
            log "[INFO] Current UID  : ${CURRENT_UID}"
            log "[OK] Three-member PXC cluster recovered"

            break
        fi
    fi

    sleep 10
done

[[ "${RECOVERY_VERIFIED}" == true ]] ||
    fail "PXC member did not automatically recover within timeout"

###############################################################################
# STEP 9 — Final validation
###############################################################################

log ""
log "[STEP 9] Validate final three-member PXC cluster"

FINAL_PODS="$(get_pxc_ready_pods)"
FINAL_COUNT="$(pod_count "${FINAL_PODS}")"

[[ "${FINAL_COUNT}" == "3" ]] ||
    fail "Expected 3 final Kubernetes-Ready PXC members, found ${FINAL_COUNT}"

while read -r pod; do
    [[ -n "${pod}" ]] || continue

    capture_wsrep "${pod}"

    wsrep_healthy "${pod}" "3" ||
        fail "${pod}: final wsrep state is not Primary/Synced/Ready"

    validate_assessment_data "${pod}" ||
        fail "${pod}: final assessment data validation failed"

done <<< "${FINAL_PODS}"

log "[OK] Final three-member cluster is Kubernetes-Ready and Primary/Synced/Ready"
log "[OK] Assessment data preserved after recovery"

###############################################################################
# STEP 10 — Evidence
###############################################################################

log ""
log "[STEP 10] Capture final Kubernetes state"

capture_kubernetes_state

log ""
log "=================================================="
log " MYSQL PXC KUBERNETES — FAILOVER TEST PASSED"
log "=================================================="
log ""
log "Failure target : ${FAIL_POD}"
log "Recovery       : automatic"
log "Final members  : ${FINAL_COUNT}"
log "Evidence       : ${EVIDENCE_FILE}"

unset ROOT_PASSWORD 2>/dev/null || true
exit 0
