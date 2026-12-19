#!/usr/bin/env bash
#
# POSTGRES KUBERNETES PITR DEMONSTRATION
#
# Real, concrete point-in-time recovery proof, reusing the existing
# customer-order-assessment SQL fixtures (already proven in Docker
# scope) against the live Kubernetes cluster, using the proven CNPG
# native clone mechanism (create_pitr_clone_cluster.sh) for the actual
# recovery -- not a simulation.
#
# Sequence:
#   1. Seed baseline orders (5001-5003)
#   2. Real backup
#   3. Insert PITR marker (order 9999) -- this is the recovery target
#   4. Capture the real timestamp of that commit
#   5. Insert post-marker "failure" activity (order 10000)
#   6. Real CNPG PITR clone, targeting the moment just after 9999
#   7. Validate against the CLONE: 5001-5003 and 9999 present,
#      10000 absent
#
# Output order: the completion banner, expected-results explanation, and
# cleanup instructions all print BEFORE the actual validation query runs,
# so the real scorecard (the query output showing what was actually
# found/not-found) is the last thing on screen -- not buried above a
# banner someone has to scroll past to see the real result.

set -Eeuo pipefail

# dbplat-clean-start: every test starts from the same clean state -- unfinished restores,
# clones, replication replicas, older runs and the workload of postgres are stopped first
# (scripts/runtime/stop_inflight.sh). Nested runs skip it; the caller is never stopped.
if [[ -z "${DBPLAT_CLEAN_START:-}" ]]; then
    export DBPLAT_CLEAN_START=1
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/scripts/runtime/stop_inflight.sh" --db postgres --caller $$ || true
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

export OBSERVABILITY_ROOT="${ROOT_DIR}/observability"
LOG_ROOT="${ROOT_DIR}/shared/logs"

cd "${ROOT_DIR}"
export OBSERVABILITY_ROOT
export LOG_ROOT
source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"

RESOURCE_LOG_DIR="${LOG_ROOT}/postgres/pitr"
mkdir -p "${RESOURCE_LOG_DIR}"
LOG_FILE="${RESOURCE_LOG_DIR}/pitr_demo_$(date +%Y%m%d_%H%M%S).log"
exec > >(tee -a "${LOG_FILE}") 2>&1

NAMESPACE="postgres"
CLUSTER_NAME="platform-postgres"
DATABASE="appdb"
ASSESSMENT_DIR="${ROOT_DIR}/db-platform/common/assessments/customer-order-assessment/postgres"

echo "=================================================="
echo " POSTGRES KUBERNETES PITR DEMONSTRATION"
echo "=================================================="
echo

get_primary() {
    kubectl get cluster "${CLUSTER_NAME}" -n "${NAMESPACE}" -o jsonpath='{.status.currentPrimary}'
}

run_sql_file() {
    local FILE="$1"
    local POD
    POD="$(get_primary)"
    kubectl exec -i -n "${NAMESPACE}" "${POD}" -c postgres -- \
        psql -U postgres -d "${DATABASE}" -v ON_ERROR_STOP=1 -f - < "${FILE}"
}

run_sql_query() {
    local QUERY="$1"
    local POD="$2"
    local NS="${3:-${NAMESPACE}}"
    kubectl exec -n "${NS}" "${POD}" -c postgres -- \
        psql -U postgres -d "${DATABASE}" -t -A -c "${QUERY}"
}

wait_for_archive() {
    local TARGET_WAL="$1"
    local POD
    POD="$(get_primary)"
    local ELAPSED=0
    while [[ "${ELAPSED}" -lt 180 ]]; do
        local LAST
        LAST="$(run_sql_query "SELECT last_archived_wal FROM pg_stat_archiver;" "${POD}")"
        if [[ "${LAST}" == "${TARGET_WAL}" ]] || [[ "${LAST}" > "${TARGET_WAL}" ]]; then
            echo "[OK] Confirmed archived: ${LAST}"
            return 0
        fi
        sleep 3
        ELAPSED=$((ELAPSED + 3))
    done
    echo "[ERROR] Timed out (180s) waiting for WAL ${TARGET_WAL} to archive."
    return 1
}

###############################################################################
# STEP 1 — Schema + seed
###############################################################################

echo "[STEP 1] Schema + baseline seed (orders 5001-5003)"
echo

run_sql_file "${ASSESSMENT_DIR}/schema.sql"
run_sql_file "${ASSESSMENT_DIR}/seed.sql"

echo "[OK] Baseline seeded"

###############################################################################
# STEP 2 — Real backup
###############################################################################

echo
echo "[STEP 2] Trigger real backup"
echo

BACKUP_NAME="pitr-demo-${CLUSTER_NAME}-$(date +%s)"

cat <<EOF_BACKUP | kubectl apply -f -
apiVersion: postgresql.cnpg.io/v1
kind: Backup
metadata:
  name: ${BACKUP_NAME}
  namespace: ${NAMESPACE}
spec:
  cluster:
    name: ${CLUSTER_NAME}
EOF_BACKUP

# Backup wait: a first base backup of a busy database (workload running) often takes
# several minutes; CloudNativePG takes it from a replica after a checkpoint.
# Progress is shown every 30s; a failed backup stops at once with its error.
BACKUP_TIMEOUT="${PITR_BACKUP_TIMEOUT:-900}"   # dbplat-pitr-backup-wait
ELAPSED=0
PHASE=""
while [[ "${ELAPSED}" -lt "${BACKUP_TIMEOUT}" ]]; do
    PHASE="$(kubectl get backup "${BACKUP_NAME}" -n "${NAMESPACE}" -o jsonpath='{.status.phase}' 2>/dev/null || echo "")"
    [[ "${PHASE}" == "completed" ]] && break
    if [[ "${PHASE}" == "failed" ]]; then
        echo "[ERROR] Backup failed: $(kubectl get backup "${BACKUP_NAME}" -n "${NAMESPACE}" -o jsonpath='{.status.error}' 2>/dev/null)"
        exit 1
    fi
    if (( ELAPSED > 0 && ELAPSED % 30 == 0 )); then
        STARTED="$(kubectl get backup "${BACKUP_NAME}" -n "${NAMESPACE}" -o jsonpath='{.status.startedAt}' 2>/dev/null || true)"
        echo "[INFO] Backup still ${PHASE:-pending} after ${ELAPSED}s${STARTED:+ (started ${STARTED})} -- waiting up to ${BACKUP_TIMEOUT}s"
    fi
    sleep 3
    ELAPSED=$((ELAPSED + 3))
done

if [[ "${PHASE}" != "completed" ]]; then
    echo "[ERROR] Backup did not complete within ${BACKUP_TIMEOUT}s (last phase: ${PHASE:-unknown})."
    echo "[ERROR] The backup keeps running in the cluster; check: kubectl get backup -n ${NAMESPACE}"
    exit 1
fi

echo "[OK] Backup completed"

###############################################################################
# STEP 3 — PITR marker (order 9999) — this is the recovery target
###############################################################################

echo
echo "[STEP 3] Insert PITR marker (order 9999)"
echo

run_sql_file "${ASSESSMENT_DIR}/pitr_marker.sql"

PRIMARY_POD="$(get_primary)"

echo "[OK] Marker inserted on ${PRIMARY_POD}"

###############################################################################
# STEP 4 — Capture the real commit time and force it into the archive
###############################################################################

echo
echo "[STEP 4] Capture recovery target timestamp"
echo

RECOVERY_TARGET_RAW="$(run_sql_query "SELECT created_at AT TIME ZONE 'UTC' FROM customer_orders WHERE order_id=9999;" "${PRIMARY_POD}")"

# FIX: the row's created_at column is evaluated before the transaction's
# actual WAL commit record is written, so it can be a hair earlier than
# what recovery_target_time actually compares against. Targeting the
# exact captured value risks landing just before the real commit and
# excluding the marker row itself (confirmed empirically: order 9999
# came back NOT_FOUND on the first real run of this script, while 10000
# was correctly excluded). A 1-second buffer safely clears this boundary
# without risking pulling in the later, genuinely-unwanted order 10000
# activity (which happens well after, not within a second of, the marker).
RECOVERY_TARGET="$(run_sql_query "SELECT to_char(('${RECOVERY_TARGET_RAW}'::timestamp + interval '1 second'), 'YYYY-MM-DD HH24:MI:SS.US\"+00\"');" "${PRIMARY_POD}")"

echo "[OK] Recovery target (order 9999 commit time): ${RECOVERY_TARGET}"

WAL_AFTER_MARKER="$(run_sql_query "SELECT pg_walfile_name(pg_switch_wal());" "${PRIMARY_POD}")"

echo "[INFO] Waiting for WAL segment ${WAL_AFTER_MARKER} to archive (proves the target is real, replayable)"

wait_for_archive "${WAL_AFTER_MARKER}"

###############################################################################
# STEP 5 — Post-marker "failure" activity (order 10000)
###############################################################################

echo
echo "[STEP 5] Insert post-marker activity (order 10000 — should NOT survive recovery)"
echo

run_sql_file "${ASSESSMENT_DIR}/post_pitr.sql"

WAL_AFTER_FAILURE="$(run_sql_query "SELECT pg_walfile_name(pg_switch_wal());" "${PRIMARY_POD}")"

echo "[INFO] Waiting for WAL segment ${WAL_AFTER_FAILURE} to archive"

wait_for_archive "${WAL_AFTER_FAILURE}"

echo "[OK] Order 10000 inserted and archived — original cluster now has the 'failure' state"

###############################################################################
# STEP 6 — Real CNPG PITR clone, recovering to just after order 9999
###############################################################################

echo
echo "[STEP 6] Clone cluster via real PITR to: ${RECOVERY_TARGET}"
echo

kubectl delete cluster platform-postgres-pitr -n "${NAMESPACE}" --ignore-not-found=true --wait=true

bash "${ROOT_DIR}/db-platform/postgres/pitr/kubernetes/create_pitr_clone_cluster.sh" "${RECOVERY_TARGET}"

###############################################################################
# STEP 7 — Validate against the CLONE (not the original)
###############################################################################

echo
echo "[STEP 7] Locate clone pod"
echo

PITR_POD="$(kubectl get pods -n "${NAMESPACE}" -l cnpg.io/cluster=platform-postgres-pitr -o jsonpath='{.items[0].metadata.name}')"

echo "[INFO] Clone pod: ${PITR_POD}"

echo
echo "=================================================="
echo " POSTGRES KUBERNETES PITR DEMONSTRATION COMPLETE"
echo "=================================================="
echo
echo "[INFO] Expected: 5001, 5002, 5003, 9999 all FOUND/PASS."
echo "[INFO] Expected: 10000 NOT_FOUND/PASS (correctly excluded —"
echo "[INFO] recovery stopped precisely at the target time, before"
echo "[INFO] the post-marker 'failure' activity was ever applied)."
echo
echo "[INFO] The clone is removed automatically at the end (STEP 9). Keep it: KEEP_PITR_CLONE=1"
echo

echo "=================================================="
echo " SCORECARD — validated against the recovered clone"
echo "=================================================="
echo

kubectl exec -i -n "${NAMESPACE}" "${PITR_POD}" -c postgres -- \
    psql -U postgres -d "${DATABASE}" -f - < "${ASSESSMENT_DIR}/validation.sql"

###############################################################################
# STEP 8 — Write assessment evidence
###############################################################################
# ADDED (this session): confirmed via a real GCP run that PostgreSQL PITR
# never wrote any evidence file at all, unlike MySQL's own PITR script
# (which writes assessment_*_result.txt). ui/backend/routes/scoreboard.go
# looks for exactly that filename pattern under
# db-platform/postgres/runtime/evidence/<scope>/ -- with nothing ever
# written there, the Scoreboard correctly reported NOT_RUN even after a
# genuine, complete, successful PITR run (5/5 PASS) earlier today.
#
# Deliberately does NOT touch the STEP 7 live scorecard display above --
# this script's own header comment explicitly says that live output must
# stay "the last thing on screen," so the real, proven validation display
# is left completely alone. This re-runs the SAME read-only validation
# query a second time, in machine-parseable form (-t -A, matching
# run_sql_query()'s own existing convention), purely to determine an
# overall PASS/FAIL for the evidence file -- safe, since SELECT has no
# side effects.
echo
echo "[STEP 8] Write assessment evidence"
echo

VALIDATION_RESULT_RAW="$(
    kubectl exec -i -n "${NAMESPACE}" "${PITR_POD}" -c postgres -- \
        psql -U postgres -d "${DATABASE}" -t -A -F'|' -f - < "${ASSESSMENT_DIR}/validation.sql"
)"

ASSESSMENT_RESULT="PASS"
if echo "${VALIDATION_RESULT_RAW}" | grep -q '|FAIL$'; then
    ASSESSMENT_RESULT="FAIL"
fi

# Same state.env-first, scope.json-fallback pattern already proven in
# this script's own deploy/validate/destroy siblings this session.
SCOPE_FILE="${ROOT_DIR}/runtime/state/scope.json"
STATE_FILE="${ROOT_DIR}/db-platform/postgres/runtime/state.env"
EVIDENCE_SCOPE="kubernetes"

if [[ -f "${STATE_FILE}" ]]; then
    STATE_PROVIDER="$(grep '^CLOUD_PROVIDER=' "${STATE_FILE}" | cut -d= -f2-)"
    [[ -n "${STATE_PROVIDER}" ]] && EVIDENCE_SCOPE="${STATE_PROVIDER}"
elif [[ -f "${SCOPE_FILE}" ]]; then
    EVIDENCE_SCOPE="$(python3 -c "
import json
try:
    with open('${SCOPE_FILE}') as f:
        print(json.load(f).get('provider', 'kubernetes'))
except Exception:
    print('kubernetes')
")"
fi

case "${EVIDENCE_SCOPE}" in local|minikube|kind|vm) EVIDENCE_SCOPE="kubernetes" ;; esac   # dbplat-pitr-scope-normalise
EVIDENCE_DIR="${ROOT_DIR}/db-platform/postgres/runtime/evidence/${EVIDENCE_SCOPE}"
mkdir -p "${EVIDENCE_DIR}"
EVIDENCE_FILE="${EVIDENCE_DIR}/assessment_$(date +%Y%m%d_%H%M%S)_result.txt"

{
    echo "=================================================="
    echo " POSTGRESQL KUBERNETES PITR ASSESSMENT"
    echo "=================================================="
    echo
    echo "Platform             : postgres"
    echo "Scope                : ${EVIDENCE_SCOPE}"
    echo "Assessment           : customer-order-assessment"
    echo "Result               : ${ASSESSMENT_RESULT}"
    echo
    echo "Cluster              : ${CLUSTER_NAME}"
    echo "Namespace            : ${NAMESPACE}"
    echo
    echo "Backup               : ${BACKUP_NAME}"
    echo "Recovery target      : ${RECOVERY_TARGET}"
    echo
    echo "Validation rows (order_id|row_count|actual|result):"
    echo "${VALIDATION_RESULT_RAW}"
} > "${EVIDENCE_FILE}"

echo "[INFO] Evidence written: ${EVIDENCE_FILE}"

###############################################################################
# STEP 9 -- Remove the PITR clone  (dbplat-pitr-clone-cleanup)
# The scorecard and evidence are already captured above, so the clone has done
# its job. Leaving it running costs CPU/memory and made later actions see two
# CNPG clusters (PMM DEPLOY: "Expected exactly one CNPG cluster; found 2").
# Same idea as MySQL PITR STEP 13. A cleanup problem only warns -- it never
# turns a finished assessment into a failure. KEEP_PITR_CLONE=1 keeps it.
###############################################################################
echo
if [[ "${KEEP_PITR_CLONE:-0}" == "1" ]]; then
    echo "[STEP 9] KEEP_PITR_CLONE=1 -- leaving platform-postgres-pitr running for inspection"
    echo "         remove it later: bash ${ROOT_DIR}/db-platform/postgres/pitr/destroy/destroy_pitr_clone.sh"
else
    echo "[STEP 9] Remove the PITR clone (evidence is saved)"
    echo "  \$ kubectl delete cluster.postgresql.cnpg.io platform-postgres-pitr -n ${NAMESPACE} --wait=true --timeout=120s"
    if kubectl delete cluster.postgresql.cnpg.io platform-postgres-pitr -n "${NAMESPACE}" \
            --ignore-not-found=true --wait=true --timeout=120s 2>&1 | sed 's/^/    /'; then
        echo "[OK] PITR clone removed -- only ${CLUSTER_NAME} is left"
    else
        echo "[WARN] Could not remove the PITR clone; the next clean start removes it"
    fi
fi

if [[ "${ASSESSMENT_RESULT}" != "PASS" ]]; then
    exit 1
fi
