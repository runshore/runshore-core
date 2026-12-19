#!/usr/bin/env bash

set -euo pipefail

export SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"
export OBSERVABILITY_ROOT="${ROOT_DIR}/observability"
LOG_ROOT="${ROOT_DIR}/shared/logs"

cd "${ROOT_DIR}"
export OBSERVABILITY_ROOT
export LOG_ROOT

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/splunk.env"

POSTGRES_NAMESPACE="postgres"
POSTGRES_CLUSTER_NAME="platform-postgres"

STATE_DIR="${ROOT_DIR}/runtime/state/splunk-registration"
STATE_FILE="${STATE_DIR}/postgres-kubernetes.json"

PIPELINE_ONLY=false
if [[ "${1:-}" == "--pipeline-only" ]]; then
    PIPELINE_ONLY=true
fi

echo
echo "=================================================="
echo " VALIDATE POSTGRES SPLUNK REGISTRATION"
echo "=================================================="

echo
echo "[STEP 1] Validate DaemonSet rollout"

kubectl rollout status daemonset/postgres-fluentbit -n "${POSTGRES_NAMESPACE}" --timeout=30s

echo
echo "[STEP 2] Check for pipeline errors in Fluent Bit logs"

ERRORS="$(
  kubectl logs -n "${POSTGRES_NAMESPACE}" -l app=postgres-fluentbit --tail=200 2>/dev/null |
    grep -iE "permission denied|mem buf overlimit|exec:.*no such file" || true
)"

if [[ -n "${ERRORS}" ]]; then
  echo "[ERROR] Fluent Bit pipeline errors detected:"
  echo "${ERRORS}"
  exit 1
fi

echo "[OK] No known pipeline errors detected"

echo
echo "[STEP 3] Confirm the HEC secret exists"

kubectl get secret postgres-splunk-hec -n "${POSTGRES_NAMESPACE}" >/dev/null

echo "[OK] postgres-splunk-hec secret present"

if [[ "${PIPELINE_ONLY}" == "true" ]]; then
    echo
    echo "[OK] Pipeline-only validation passed"
    echo "[INFO] Skipped end-to-end delivery proof (--pipeline-only)."
    exit 0
fi

###############################################################################
# CHANGED (this session): validate.sh previously stopped here and
# explicitly told the operator to check Splunk Web manually -- it never
# proved delivery itself. Re-running validate.sh independently (not via
# register.sh) now performs the same real end-to-end proof register.sh
# does, so validation genuinely re-confirms registration rather than
# only re-confirming pipeline health. Refreshes the persisted state
# marker either way.
###############################################################################

source "${OBSERVABILITY_ROOT}/splunk/lib/ensure_splunk_hec_token.sh"

echo
echo "[STEP 4] Generate PostgreSQL validation event"

PRIMARY_POD="$(
    kubectl get cluster "${POSTGRES_CLUSTER_NAME}" -n "${POSTGRES_NAMESPACE}" \
        -o jsonpath='{.status.currentPrimary}'
)"

if [[ -z "${PRIMARY_POD}" ]]; then
    echo "[ERROR] Could not resolve the PostgreSQL primary pod."
    exit 1
fi

VALIDATION_MARKER="POSTGRES_SPLUNK_VALIDATION_$(date +%s)_${RANDOM}"

kubectl exec -i -n "${POSTGRES_NAMESPACE}" "${PRIMARY_POD}" -c postgres -- \
    psql -U postgres -d postgres -v ON_ERROR_STOP=1 \
    -c "DO \$\$ BEGIN RAISE WARNING '${VALIDATION_MARKER}'; END \$\$;"

echo "[OK] Validation event issued (marker: ${VALIDATION_MARKER})"

echo
echo "[INFO] Confirming the event reached the PostgreSQL container log..."

CONTAINER_LOG_CONFIRMED=false
for attempt in $(seq 1 15); do
    if kubectl logs -n "${POSTGRES_NAMESPACE}" "${PRIMARY_POD}" -c postgres --since=2m 2>/dev/null \
        | grep -q "${VALIDATION_MARKER}"
    then
        CONTAINER_LOG_CONFIRMED=true
        break
    fi
    sleep 2
done

if [[ "${CONTAINER_LOG_CONFIRMED}" != "true" ]]; then
    echo "[ERROR] Validation marker did not appear in the PostgreSQL container log within 30s."
    mkdir -p "${STATE_DIR}"
    cat > "${STATE_FILE}" <<EOF_STATE
{
  "status": "ERROR",
  "reason": "Event did not appear in container log",
  "marker": "${VALIDATION_MARKER}",
  "verified_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF_STATE
    exit 1
fi

echo "[OK] Validation event confirmed in PostgreSQL container log"

echo
echo "[STEP 5] Confirm event delivery in Splunk"

SPLUNK_EVENT_CONFIRMED=false
for attempt in $(seq 1 15); do
    SEARCH_RESULT="$(
        kubectl exec -n "${SPLUNK_NAMESPACE}" "${SPLUNK_POD}" -- sh -c "
            curl -sk -u admin:${_splunk_admin_password} \
                'https://localhost:8089/services/search/jobs/export' \
                -d output_mode=json \
                -d earliest_time=-5m \
                --data-urlencode 'search=search index=main sourcetype=\"postgresql:postgres\" \"${VALIDATION_MARKER}\"'
        " 2>/dev/null || true
    )"

    if echo "${SEARCH_RESULT}" | grep -q "${VALIDATION_MARKER}"; then
        SPLUNK_EVENT_CONFIRMED=true
        break
    fi

    sleep 2
done

if [[ "${SPLUNK_EVENT_CONFIRMED}" != "true" ]]; then
    echo "[ERROR] Validation marker did not arrive in Splunk within 30s."
    mkdir -p "${STATE_DIR}"
    cat > "${STATE_FILE}" <<EOF_STATE
{
  "status": "ERROR",
  "reason": "Event did not arrive in Splunk within timeout",
  "marker": "${VALIDATION_MARKER}",
  "verified_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF_STATE
    exit 1
fi

echo "[OK] Validation event confirmed in Splunk (index=main sourcetype=\"postgresql:postgres\")"

mkdir -p "${STATE_DIR}"
cat > "${STATE_FILE}" <<EOF_STATE
{
  "status": "REGISTERED",
  "marker": "${VALIDATION_MARKER}",
  "verified_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF_STATE

echo
echo "[OK] Postgres Splunk registration validated end-to-end"
