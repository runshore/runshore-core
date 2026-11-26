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
source "${OBSERVABILITY_ROOT}/splunk/lib/ensure_splunk_hec_token.sh"

INTEGRATION_ROOT="${OBSERVABILITY_ROOT}/splunk/postgres-splunk-integration/deploy"
POSTGRES_NAMESPACE="postgres"
POSTGRES_CLUSTER_NAME="platform-postgres"

# CHANGED (this session): previously this script reported success based
# solely on Fluent Bit DaemonSet health -- confirmed a real gap: DaemonSet
# health proves the PIPELINE is healthy, not that any actual PostgreSQL
# log event has ever reached Splunk. With log_statement=none and
# log_min_duration_statement=-1 (confirmed live), normal database
# activity does not reliably produce log lines at all, so a healthy but
# genuinely empty pipeline was previously indistinguishable from a
# working one. Steps 8-9 below generate a real, deterministic log event
# via RAISE WARNING (does not require changing PostgreSQL's logging
# config) and prove it reaches Splunk -- same behavioral contract as the
# proven Docker registration reference
# (observability/splunk/registration/docker/postgres/register.sh Steps
# 6-7), adapted to Kubernetes primitives (kubectl exec psql instead of
# docker exec; kubectl exec into the Splunk pod for the verification
# search instead of a local curl, reusing the same authenticated
# session ensure_splunk_hec_token.sh already established above).
#
# On success, a state marker is persisted so the Go backend's
# registration-status check (discoverSplunkRegistrationKubernetes) can
# report REGISTERED based on PROVEN delivery, not pipeline health alone.

STATE_DIR="${ROOT_DIR}/runtime/state/splunk-registration"
STATE_FILE="${STATE_DIR}/postgres-kubernetes.json"

echo
echo "=================================================="
echo " REGISTER POSTGRES LOGS INTO SPLUNK"
echo "=================================================="

echo
echo "[STEP 1] Resolve Splunk HEC token"
echo "[INFO] Reuses an existing 'postgres_hec_token' if one is already"
echo "[INFO] configured in Splunk, or creates one. Self-heals across a"
echo "[INFO] Splunk reinstall (see ensure_splunk_hec_token.sh)."

ensure_splunk_hec_token postgres_hec_token main >/dev/null
HEC_TOKEN="${_splunk_hec_token_result}"

if [[ -z "${HEC_TOKEN}" ]]; then
  echo "[ERROR] Could not resolve a Splunk HEC token"
  exit 1
fi

echo "[OK] HEC token resolved"

echo
echo "[STEP 2] Converge Postgres-local HEC Secret"

kubectl create secret generic postgres-splunk-hec \
  -n "${POSTGRES_NAMESPACE}" \
  --from-literal=SPLUNK_HEC_TOKEN="${HEC_TOKEN}" \
  --dry-run=client -o yaml | kubectl apply -f -

echo
echo "[STEP 3] Apply RBAC"

kubectl apply -f "${INTEGRATION_ROOT}/fluent-bit-rbac.yaml"

echo
echo "[STEP 4] Apply Fluent Bit configuration"

kubectl apply -f "${INTEGRATION_ROOT}/fluent-bit-config.yaml"

echo
echo "[STEP 5] Apply Fluent Bit DaemonSet"

kubectl apply -f "${INTEGRATION_ROOT}/fluent-bit-daemonset.yaml"

echo
echo "[STEP 6] Wait for DaemonSet rollout"

kubectl rollout restart daemonset/postgres-fluentbit -n "${POSTGRES_NAMESPACE}"
kubectl rollout status daemonset/postgres-fluentbit -n "${POSTGRES_NAMESPACE}" --timeout=120s

echo
echo "[STEP 7] Validate pipeline health"

bash "${SCRIPT_DIR}/validate.sh" --pipeline-only

###############################################################################
# STEP 8 — Generate and confirm a deterministic PostgreSQL log event
#
# RAISE WARNING is used specifically because PostgreSQL's default
# log_min_messages is 'warning' -- confirmed live for this cluster --
# so this reaches the container log without requiring any change to
# PostgreSQL's logging configuration, per requirement 3.
###############################################################################

echo
echo "[STEP 8] Generate PostgreSQL registration event"

PRIMARY_POD="$(
    kubectl get cluster "${POSTGRES_CLUSTER_NAME}" -n "${POSTGRES_NAMESPACE}" \
        -o jsonpath='{.status.currentPrimary}'
)"

if [[ -z "${PRIMARY_POD}" ]]; then
    echo "[ERROR] Could not resolve the PostgreSQL primary pod."
    exit 1
fi

REGISTRATION_MARKER="POSTGRES_SPLUNK_REGISTRATION_$(date +%s)_${RANDOM}"

kubectl exec -i -n "${POSTGRES_NAMESPACE}" "${PRIMARY_POD}" -c postgres -- \
    psql -U postgres -d postgres -v ON_ERROR_STOP=1 \
    -c "DO \$\$ BEGIN RAISE WARNING '${REGISTRATION_MARKER}'; END \$\$;"

echo "[OK] Registration event issued (marker: ${REGISTRATION_MARKER})"

echo
echo "[INFO] Confirming the event reached the PostgreSQL container log..."

CONTAINER_LOG_CONFIRMED=false
for attempt in $(seq 1 15); do
    if kubectl logs -n "${POSTGRES_NAMESPACE}" "${PRIMARY_POD}" -c postgres --since=2m 2>/dev/null \
        | grep -q "${REGISTRATION_MARKER}"
    then
        CONTAINER_LOG_CONFIRMED=true
        break
    fi
    sleep 2
done

if [[ "${CONTAINER_LOG_CONFIRMED}" != "true" ]]; then
    echo "[ERROR] Registration marker did not appear in the PostgreSQL container log within 30s."
    echo "[ERROR] Marker: ${REGISTRATION_MARKER}"
    exit 1
fi

echo "[OK] Registration event confirmed in PostgreSQL container log"

###############################################################################
# STEP 9 — Confirm the event actually arrived in Splunk
#
# Reuses the SAME authenticated Splunk session ensure_splunk_hec_token
# already established (SPLUNK_POD / _splunk_admin_password), querying
# the Splunk REST search API via kubectl exec -- same
# scope-appropriate pattern as the token-resolution helper itself,
# rather than assuming a local curl can reach the Splunk service
# directly.
###############################################################################

echo
echo "[STEP 9] Confirm event delivery in Splunk"

SPLUNK_EVENT_CONFIRMED=false
for attempt in $(seq 1 15); do
    SEARCH_RESULT="$(
        kubectl exec -n "${SPLUNK_NAMESPACE}" "${SPLUNK_POD}" -- sh -c "
            curl -sk -u admin:${_splunk_admin_password} \
                'https://localhost:8089/services/search/jobs/export' \
                -d output_mode=json \
                -d earliest_time=-5m \
                --data-urlencode 'search=search index=main sourcetype=\"postgresql:postgres\" \"${REGISTRATION_MARKER}\"'
        " 2>/dev/null || true
    )"

    if echo "${SEARCH_RESULT}" | grep -q "${REGISTRATION_MARKER}"; then
        SPLUNK_EVENT_CONFIRMED=true
        break
    fi

    sleep 2
done

if [[ "${SPLUNK_EVENT_CONFIRMED}" != "true" ]]; then
    echo "[ERROR] Registration marker did not arrive in Splunk within 30s."
    echo "[ERROR] Marker: ${REGISTRATION_MARKER}"
    echo "[ERROR] index=main sourcetype=\"postgresql:postgres\""
    mkdir -p "${STATE_DIR}"
    cat > "${STATE_FILE}" <<EOF_STATE
{
  "status": "ERROR",
  "reason": "Event did not arrive in Splunk within timeout",
  "marker": "${REGISTRATION_MARKER}",
  "verified_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF_STATE
    exit 1
fi

echo "[OK] Registration event confirmed in Splunk (index=main sourcetype=\"postgresql:postgres\")"

###############################################################################
# Persist proof of real, end-to-end registration
###############################################################################

mkdir -p "${STATE_DIR}"
cat > "${STATE_FILE}" <<EOF_STATE
{
  "status": "REGISTERED",
  "marker": "${REGISTRATION_MARKER}",
  "verified_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF_STATE

echo
echo "=================================================="
echo " POSTGRES -> SPLUNK REGISTRATION COMPLETE"
echo "=================================================="
echo
echo "[OK] Postgres logs successfully registered into Splunk"
echo "[OK] End-to-end delivery proven -- not just pipeline health"
