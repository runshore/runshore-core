#!/usr/bin/env bash
#
# MONGODB (PSMDB) KUBERNETES PITR DEMONSTRATION
#
# Real customer_orders fixtures (db-platform/common/assessments/
# customer-order-assessment/mongodb/), real backup, real PITR marker
# (9999), real post-marker "failure" (10000, 10001), real
# PerconaServerMongoDBRestore with pitr.type=date.
#
# REQUIRES continuous PITR (oplog) archiving enabled on the cluster
# (spec.backup.pitr.enabled=true) -- the on-demand logical backup used
# by run_assessment.sh alone is not sufficient for pitr.type=date
# restores. Not yet enabled on the live deploy; enable via:
#   helm upgrade ... --set backup.pitr.enabled=true --reuse-values
# before running this, and give it a minute to start archiving oplog
# before proceeding past STEP 2.
#
# DESTRUCTIVE: PerconaServerMongoDBRestore restores IN-PLACE into
# spec.clusterName. There is no non-destructive clone option in this
# operator (unlike the Postgres CNPG approach). Do not run against a
# cluster with data you need to keep.
#
# pitr.date format: "YYYY-MM-DD HH:MM:SS" (UTC, space-separated, no
# milliseconds, no Z suffix) -- confirmed via the operator's own
# validation webhook error message on a real run.

set -Eeuo pipefail

# Record the actual assessment start in UTC for the results ledger.
ASSESSMENT_START_UTC="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"

# dbplat-clean-start: every test starts from the same clean state -- unfinished restores,
# clones, replication replicas, older runs and the workload of mongodb are stopped first
# (scripts/runtime/stop_inflight.sh). Nested runs skip it; the caller is never stopped.
if [[ -z "${DBPLAT_CLEAN_START:-}" ]]; then
    export DBPLAT_CLEAN_START=1
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/scripts/runtime/stop_inflight.sh" --db mongodb --caller $$ || true
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
export DATABASE_ROOT="${ROOT_DIR}/db-platform"
export LOG_ROOT="${ROOT_DIR}/shared/logs"
export RUNTIME_ROOT="${ROOT_DIR}/runtime"
export DATABASE_ROOT="${ROOT_DIR}/db-platform"
export LOG_ROOT="${ROOT_DIR}/shared/logs"
export RUNTIME_ROOT="${ROOT_DIR}/runtime"
source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/mongodb.env"

mkdir -p "${RESOURCE_LOG_DIR}"
LOG_FILE="${RESOURCE_LOG_DIR}/pitr_demo_$(date +%Y%m%d_%H%M%S).log"
exec > >(tee -a "${LOG_FILE}") 2>&1

NAMESPACE="mongodb"
DATABASE="assessmentdb"

# REFACTOR (this session): was a bare hardcoded literal
# STORAGE_NAME="minio-backup" -- unlike the MySQL PITR script's own
# ${MYSQL_PITR_STORAGE_NAME:-minio-backup} pattern, this had no
# override path at all and no explanation for why MinIO specifically.
# Percona's PSMDB operator, like PXC, only supports s3/filesystem
# storage types (no native GCS type) -- confirmed for PXC via its live
# CR (`type: s3`, endpointUrl pointing at in-cluster MinIO); PSMDB is
# architecturally the same operator family. MinIO remains the correct,
# intentional choice here -- this change makes that overridable and
# explicit (matching MySQL's pattern) rather than an unexplained
# literal, without changing the actual storage backend.
STORAGE_NAME="${MONGODB_PITR_STORAGE_NAME:-minio-backup}"

ASSESSMENT_DIR="${ROOT_DIR}/db-platform/common/assessments/customer-order-assessment/mongodb"

echo "=================================================="
echo " MONGODB KUBERNETES PITR DEMONSTRATION"
echo "=================================================="
echo

CLUSTER_NAME="$(kubectl get psmdb -n "${NAMESPACE}" -o jsonpath='{.items[0].metadata.name}')"
ADMIN_USER="$(kubectl -n "${NAMESPACE}" get secret "${CLUSTER_NAME}-secrets" -o jsonpath="{.data.MONGODB_DATABASE_ADMIN_USER}" | base64 --decode)"
ADMIN_PASSWORD="$(kubectl -n "${NAMESPACE}" get secret "${CLUSTER_NAME}-secrets" -o jsonpath="{.data.MONGODB_DATABASE_ADMIN_PASSWORD}" | base64 --decode)"

MONGO_URI="mongodb://${ADMIN_USER}:${ADMIN_PASSWORD}@${CLUSTER_NAME}-rs0.${NAMESPACE}.svc.cluster.local/admin?replicaSet=rs0&ssl=false"

echo "[OK] Cluster: ${CLUSTER_NAME}"
echo "[INFO] Storage: ${STORAGE_NAME}"

MONGO_POD="${CLUSTER_NAME}-rs0-0"

run_js_file() {
    local FILE="$1"
    kubectl exec -i -n "${NAMESPACE}" "${MONGO_POD}" -c mongod -- \
        mongosh "${MONGO_URI}" --quiet --file /dev/stdin < "${FILE}"
}

echo
echo "[STEP 1] Confirm continuous PITR archiving is enabled"
echo

PITR_ENABLED="$(kubectl get psmdb "${CLUSTER_NAME}" -n "${NAMESPACE}" -o jsonpath='{.spec.backup.pitr.enabled}')"

if [[ "${PITR_ENABLED}" != "true" ]]; then
    echo "[ERROR] Continuous PITR archiving is not enabled (spec.backup.pitr.enabled=${PITR_ENABLED:-unset})."
    echo "[ERROR] pitr.type=date restore requires it. Enable it first:"
    echo "  helm upgrade ${CLUSTER_NAME} percona/psmdb-db -n ${NAMESPACE} --reuse-values --set backup.pitr.enabled=true"
    echo "[ERROR] Then wait ~60s for oplog archiving to start before re-running this script."
    exit 1
fi

echo "[OK] PITR archiving enabled"

echo
echo "[STEP 2] Schema + baseline seed"
echo

run_js_file "${ASSESSMENT_DIR}/schema.js"
run_js_file "${ASSESSMENT_DIR}/seed.js"

echo "[OK] Baseline seeded"

echo
echo "[STEP 3] Trigger real backup"
echo

BACKUP_NAME="pitr-demo-$(date +%s)"

cat <<EOF_BACKUP | kubectl apply -f -
apiVersion: psmdb.percona.com/v1
kind: PerconaServerMongoDBBackup
metadata:
  name: ${BACKUP_NAME}
  namespace: ${NAMESPACE}
spec:
  clusterName: ${CLUSTER_NAME}
  storageName: ${STORAGE_NAME}
  type: logical
EOF_BACKUP

ELAPSED=0
STATE=""
while [[ "${ELAPSED}" -lt 180 ]]; do
    STATE="$(kubectl get perconaservermongodbbackup "${BACKUP_NAME}" -n "${NAMESPACE}" -o jsonpath='{.status.state}' 2>/dev/null || echo "")"
    [[ "${STATE}" == "ready" ]] && break
    [[ "${STATE}" == "error" ]] && { echo "[ERROR] Backup failed."; kubectl describe perconaservermongodbbackup "${BACKUP_NAME}" -n "${NAMESPACE}"; exit 1; }
    sleep 5
    ELAPSED=$((ELAPSED + 5))
done

if [[ "${STATE}" != "ready" ]]; then
    echo "[ERROR] Backup did not complete within 180s (last state: ${STATE:-unknown})."
    kubectl describe perconaservermongodbbackup "${BACKUP_NAME}" -n "${NAMESPACE}"
    exit 1
fi

echo "[OK] Backup completed: ${BACKUP_NAME}"

echo
echo "[STEP 4] Insert PITR marker (order 9999)"
echo

run_js_file "${ASSESSMENT_DIR}/pitr_marker.js"

MARKER_JS="$(mktemp)"
cat <<'EOF_QUERY' > "${MARKER_JS}"
use("assessmentdb");
var doc = db.customer_orders.findOne({order_id: 9999});
var t = new Date(doc.created_at.getTime() + 1000);
function pad(n) { return n < 10 ? "0" + n : "" + n; }
var formatted = t.getUTCFullYear() + "-" + pad(t.getUTCMonth() + 1) + "-" + pad(t.getUTCDate()) + " " +
    pad(t.getUTCHours()) + ":" + pad(t.getUTCMinutes()) + ":" + pad(t.getUTCSeconds());
print(formatted);
EOF_QUERY

RECOVERY_TARGET="$(run_js_file "${MARKER_JS}" | tail -1)"
rm -f "${MARKER_JS}"

echo "[OK] Recovery target (9999 commit time + 1s buffer): ${RECOVERY_TARGET}"

echo
echo "[STEP 5] Insert post-marker activity (orders 10000/10001 — should NOT survive recovery)"
echo

run_js_file "${ASSESSMENT_DIR}/post_pitr.js"

echo "[OK] Post-marker orders inserted"

# >>> dbplat-mongo-pitr-oplog-wait >>>
# Wait until PBM has really archived oplog covering the recovery target, instead of a
# fixed sleep (90s was not always enough: "there is no oplogs that can cover the
# date/time"). PBM lists archived ranges as "YYYY-MM-DDTHH:MM:SS - YYYY-MM-DDTHH:MM:SS".
OPLOG_TIMEOUT="${MONGODB_PITR_OPLOG_TIMEOUT:-600}"
TARGET_ISO="${RECOVERY_TARGET/ /T}"
echo
echo "[INFO] Waiting for archived oplog to cover ${RECOVERY_TARGET} (up to ${OPLOG_TIMEOUT}s)"
ELAPSED=0
OPLOG_COVERED=""
LAST_RANGES=""
while :; do
    LAST_RANGES="$(
        kubectl exec -n "${NAMESPACE}" "${MONGO_POD}" -c backup-agent -- pbm list 2>/dev/null |
        sed -nE 's/^[[:space:]]*([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})[[:space:]]+-[[:space:]]+([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}).*/\1 \2/p' || true
    )"
    while read -r R_START R_END; do
        [[ -n "${R_START}" ]] || continue
        if [[ ! "${R_START}" > "${TARGET_ISO}" && ! "${R_END}" < "${TARGET_ISO}" ]]; then
            OPLOG_COVERED="${R_START} - ${R_END}"
            break
        fi
    done <<< "${LAST_RANGES}"
    if [[ -n "${OPLOG_COVERED}" ]]; then
        echo "[OK] Archived oplog covers the target (${OPLOG_COVERED}) after ${ELAPSED}s"
        break
    fi
    if (( ELAPSED >= OPLOG_TIMEOUT )); then
        echo "[ERROR] Archived oplog still does not cover ${RECOVERY_TARGET} after ${ELAPSED}s."
        echo "[ERROR] Archived ranges: ${LAST_RANGES:-none}"
        echo "[ERROR] Check PITR (backup.pitr.enabled, oplogSpanMin) and the backup-agent log."
        exit 1
    fi
    if (( ELAPSED % 30 == 0 )); then
        echo "[INFO] Oplog archived up to: $(printf '%s\n' "${LAST_RANGES}" | awk 'NF{e=$2} END{print (e==""?"nothing yet":e)}') (${ELAPSED}s)"
    fi
    sleep 10
    ELAPSED=$((ELAPSED + 10))
done
# <<< dbplat-mongo-pitr-oplog-wait <<<

echo
echo "[STEP 6] Real PITR restore (DESTRUCTIVE — restores in-place into ${CLUSTER_NAME})"
echo

RESTORE_NAME="pitr-demo-restore-$(date +%s)"

cat <<EOF_RESTORE | kubectl apply -f -
apiVersion: psmdb.percona.com/v1
kind: PerconaServerMongoDBRestore
metadata:
  name: ${RESTORE_NAME}
  namespace: ${NAMESPACE}
spec:
  clusterName: ${CLUSTER_NAME}
  backupName: ${BACKUP_NAME}
  pitr:
    type: date
    date: "${RECOVERY_TARGET}"
EOF_RESTORE

ELAPSED=0
STATE=""
while [[ "${ELAPSED}" -lt 300 ]]; do
    STATE="$(kubectl get perconaservermongodbrestore "${RESTORE_NAME}" -n "${NAMESPACE}" -o jsonpath='{.status.state}' 2>/dev/null || echo "")"
    [[ "${STATE}" == "ready" ]] && break
    [[ "${STATE}" == "error" ]] && { echo "[ERROR] Restore failed."; kubectl describe perconaservermongodbrestore "${RESTORE_NAME}" -n "${NAMESPACE}"; exit 1; }
    sleep 5
    ELAPSED=$((ELAPSED + 5))
done

if [[ "${STATE}" != "ready" ]]; then
    echo "[ERROR] Restore did not complete within 300s (last state: ${STATE:-unknown})."
    kubectl describe perconaservermongodbrestore "${RESTORE_NAME}" -n "${NAMESPACE}"
    exit 1
fi

echo "[OK] Restore completed"

echo
echo "[STEP 7] Validate restored data"
echo

run_js_file "${ASSESSMENT_DIR}/validation.js"

echo
echo "[STEP 8] Write assessment evidence"
echo

# ADDED (this session): same gap as Postgres's PITR script -- confirmed
# via the UI Scoreboard that MongoDB showed NOT_RUN across every scope
# despite validation.js already computing and printing a real overall
# PASS/FAIL result to the console. That result was simply never
# captured into a file the Scoreboard could discover. Genuinely simpler
# than Postgres's fix: validation.js already prints an unambiguous
# "ASSESSMENT RESULT : PASS" / "... : FAIL" line -- this greps that
# exact line out of the live console output already captured by this
# script's own `exec > >(tee -a "${LOG_FILE}")` at the top, rather than
# re-running the validation a second time.
ASSESSMENT_RESULT="$(
    grep "ASSESSMENT RESULT :" "${LOG_FILE}" | tail -1 | sed -E 's/.*ASSESSMENT RESULT : *//'
)"

if [[ "${ASSESSMENT_RESULT}" != "PASS" && "${ASSESSMENT_RESULT}" != "FAIL" ]]; then
    echo "[WARN] Could not determine assessment result from validation output -- defaulting to FAIL"
    ASSESSMENT_RESULT="FAIL"
fi

SCOPE_FILE="${ROOT_DIR}/runtime/state/scope.json"
EVIDENCE_SCOPE="kubernetes"

if [[ -f "${SCOPE_FILE}" ]]; then
    EVIDENCE_SCOPE="$(python3 -c "
import json
try:
    with open('${SCOPE_FILE}') as f:
        print(json.load(f).get('provider', 'kubernetes'))
except Exception:
    print('kubernetes')
")"
fi

EVIDENCE_DIR="${ROOT_DIR}/db-platform/mongodb/runtime/evidence/${EVIDENCE_SCOPE}"
mkdir -p "${EVIDENCE_DIR}"
EVIDENCE_FILE="${EVIDENCE_DIR}/assessment_$(date +%Y%m%d_%H%M%S)_result.txt"
ASSESSMENT_END_UTC="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"

{
    echo "=================================================="
    echo " MONGODB KUBERNETES PITR ASSESSMENT"
    echo "=================================================="
    echo
    echo "Platform             : mongodb"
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
    echo "Recovery target      : ${RECOVERY_TARGET}"
} > "${EVIDENCE_FILE}"

echo "[INFO] Evidence written: ${EVIDENCE_FILE}"

if [[ "${ASSESSMENT_RESULT}" != "PASS" ]]; then
    exit 1
fi
