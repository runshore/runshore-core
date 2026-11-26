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

SYBASE_NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
SYBASE_DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"
SYBASE_SERVER="${SYBASE_SERVER:-SYBASE}"
SYBASE_USER="${SYBASE_USER:-sa}"
SYBASE_PROFILE="${SYBASE_PROFILE:-/opt/sap/SYBASE.sh}"
SYBASE_SECRET="${SYBASE_SECRET:-platform-sybase-credentials}"
COLLECTOR_CONTAINER="${SYBASE_COLLECTOR_CONTAINER:-sybase-splunk-collector}"
HEC_SECRET="${SYBASE_HEC_SECRET_NAME:-sybase-splunk-hec}"

STATE_DIR="${ROOT_DIR}/runtime/state/splunk-registration"
STATE_FILE="${STATE_DIR}/sybase-kubernetes.json"

PIPELINE_ONLY=false
if [[ "${1:-}" == "--pipeline-only" ]]; then
    PIPELINE_ONLY=true
fi

echo
echo "=================================================="
echo " VALIDATE SYBASE SPLUNK REGISTRATION"
echo "=================================================="

echo
echo "[STEP 1] Validate Fluent Bit collector container"

SYBASE_POD_LOCAL="$(
    kubectl get pods \
        -n "${SYBASE_NAMESPACE}" \
        -l app.kubernetes.io/instance="${SYBASE_DEPLOYMENT}" \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

[[ -n "${SYBASE_POD_LOCAL}" ]] || {
    echo "[ERROR] No running Sybase Pod discovered."
    exit 1
}

COLLECTOR_READY="$(
    kubectl get pod "${SYBASE_POD_LOCAL}" \
        -n "${SYBASE_NAMESPACE}" \
        -o jsonpath="{range .status.containerStatuses[?(@.name=='${COLLECTOR_CONTAINER}')]}{.ready}{end}" \
        2>/dev/null || true
)"

if [[ "${COLLECTOR_READY}" != "true" ]]; then
    echo "[ERROR] Fluent Bit collector container is not Ready: ${SYBASE_POD_LOCAL}"
    exit 1
fi

echo "[OK] Fluent Bit collector container Ready: ${SYBASE_POD_LOCAL}"

echo
echo "[STEP 2] Check for pipeline errors in Fluent Bit logs"

ERRORS="$(
  kubectl logs -n "${SYBASE_NAMESPACE}" "${SYBASE_POD_LOCAL}" -c "${COLLECTOR_CONTAINER}" --tail=200 2>/dev/null |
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

kubectl get secret "${HEC_SECRET}" -n "${SYBASE_NAMESPACE}" >/dev/null

echo "[OK] ${HEC_SECRET} secret present"

if [[ "${PIPELINE_ONLY}" == "true" ]]; then
    echo
    echo "[OK] Pipeline-only validation passed"
    echo "[INFO] Skipped end-to-end delivery proof (--pipeline-only)."
    exit 0
fi

source "${OBSERVABILITY_ROOT}/splunk/lib/ensure_splunk_hec_token.sh"

echo
echo "[STEP 4] Retrieve Sybase administrative credentials"

kubectl get secret "${SYBASE_SECRET}" \
    -n "${SYBASE_NAMESPACE}" >/dev/null 2>&1 || {
    echo "[ERROR] Sybase credentials Secret not found: ${SYBASE_NAMESPACE}/${SYBASE_SECRET}"
    exit 1
}

SYBASE_PASSWORD="$(
    kubectl get secret "${SYBASE_SECRET}" \
        -n "${SYBASE_NAMESPACE}" \
        -o jsonpath='{.data.password}' |
    base64 --decode
)"

[[ -n "${SYBASE_PASSWORD}" ]] || {
    echo "[ERROR] Sybase password is empty in ${SYBASE_SECRET}"
    exit 1
}

echo "[OK] Sybase administrative credentials retrieved"

echo
echo "[STEP 5] Generate Sybase validation event"

# NOTE (confirmed live this session, via SAP KBA 2749379 and direct
# empirical testing): `WITH LOG` is a Microsoft SQL Server RAISERROR
# option and does not exist in Sybase ASE -- every variant tried with
# it failed identically ("Incorrect syntax near 'log'"), regardless of
# quoting, comma placement, registration status, or an inline message
# string. The real ASE mechanism is different: whether a message
# reaches the server's own errorlog (in addition to the client) is a
# property set at REGISTRATION time via sp_addmessage's 4th parameter,
# not a clause on raiserror itself. Confirmed live: sp_addmessage with
# a format-string placeholder (%1!) and the log flag set, followed by
# raiserror passing the marker as a substituted argument, writes the
# message to BOTH the client and /shared-logs/SYBASE.log. The
# 'replace' flag makes re-registration on every run idempotent.
#
# Also confirmed live: kubectl exec's own exit code does not reliably
# reflect a real SQL-level syntax error under isql -b -- the original
# broken version printed a syntax error and "[OK] Validation event
# issued" in the same run. This version captures isql's output and
# greps for the marker before declaring success, instead of trusting
# the process exit code alone.

VALIDATION_MARKER="SYBASE_SPLUNK_VALIDATION_$(date +%s)_${RANDOM}"

ISQL_OUTPUT="$(
    kubectl exec \
        -n "${SYBASE_NAMESPACE}" \
        "${SYBASE_POD_LOCAL}" \
        -c sybase \
        -- \
        bash -c "
cat >/tmp/sybase-splunk-validation.sql <<'SQL_FILE'
sp_addmessage 20001, 'Splunk validation marker: %1!', null, true, 'replace'
go
raiserror 20001, '${VALIDATION_MARKER}'
go
SQL_FILE

chown sybase:sybase /tmp/sybase-splunk-validation.sql

su - sybase -c '
export LANG=C
export LC_ALL=C

source ${SYBASE_PROFILE} >/dev/null 2>&1

/opt/sap/OCS-16_1/bin/isql \
    -b \
    -U${SYBASE_USER} \
    -P${SYBASE_PASSWORD} \
    -S${SYBASE_SERVER} \
    -i /tmp/sybase-splunk-validation.sql
'
" 2>&1
)"

echo "${ISQL_OUTPUT}"

if ! grep -q "${VALIDATION_MARKER}" <<< "${ISQL_OUTPUT}"
then
    echo "[ERROR] Failed to issue validation event -- marker not found in isql output."
    exit 1
fi

echo "[OK] Validation event issued (marker: ${VALIDATION_MARKER})"

echo
echo "[INFO] Confirming the event reached /shared-logs/SYBASE.log..."

SHARED_LOG_CONFIRMED=false
for attempt in $(seq 1 15); do
    if kubectl exec -n "${SYBASE_NAMESPACE}" "${SYBASE_POD_LOCAL}" -c sybase -- \
        grep -q "${VALIDATION_MARKER}" /shared-logs/SYBASE.log 2>/dev/null
    then
        SHARED_LOG_CONFIRMED=true
        break
    fi
    sleep 2
done

if [[ "${SHARED_LOG_CONFIRMED}" != "true" ]]; then
    echo "[ERROR] Validation marker did not appear in /shared-logs/SYBASE.log within 30s."
    echo "[INFO] The RAISERROR WITH LOG mechanism may not be reaching this log file as"
    echo "[INFO] expected -- inspect /shared-logs/SYBASE.log directly to confirm what"
    echo "[INFO] real server-logged events look like."
    mkdir -p "${STATE_DIR}"
    cat > "${STATE_FILE}" <<EOF_STATE
{
  "status": "ERROR",
  "reason": "Event did not appear in /shared-logs/SYBASE.log",
  "marker": "${VALIDATION_MARKER}",
  "verified_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF_STATE
    exit 1
fi

echo "[OK] Validation event confirmed in /shared-logs/SYBASE.log"

echo
echo "[STEP 6] Confirm event delivery in Splunk"

# FIX (confirmed live this session): ensure_splunk_hec_token.sh (sourced
# above) sets BOTH SPLUNK_POD and _splunk_admin_password together, as a
# side effect of its _discover_splunk_admin_auth() function -- but that
# function was never actually called anywhere in this script (only
# sourced). An earlier fix this session added a separate manual
# SPLUNK_POD discovery step that found the right pod but never touched
# the password, leaving it genuinely empty (confirmed live: length 0)
# and causing every search below to fail with "Unauthorized". Calling
# the library's own function here sets both correctly in one proven
# call, using its established two-tier discovery (the splunk-connect
# label first, falling back to name-matching "standalone").
_discover_splunk_admin_auth

[[ -n "${SPLUNK_POD}" && -n "${_splunk_admin_password}" ]] || {
    echo "[ERROR] Unable to resolve Splunk pod/admin credentials for search."
    exit 1
}

SPLUNK_EVENT_CONFIRMED=false
for attempt in $(seq 1 15); do
    SEARCH_RESULT="$(
        kubectl exec -n "${SPLUNK_NAMESPACE}" "${SPLUNK_POD}" -- sh -c "
            curl -sk -u admin:${_splunk_admin_password} \
                'https://localhost:8089/services/search/jobs/export' \
                -d output_mode=json \
                -d earliest_time=-5m \
                --data-urlencode 'search=search index=main sourcetype=\"sybase:ase\" \"${VALIDATION_MARKER}\"'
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

echo "[OK] Validation event confirmed in Splunk (index=main sourcetype=\"sybase:ase\")"

mkdir -p "${STATE_DIR}"
cat > "${STATE_FILE}" <<EOF_STATE
{
  "status": "REGISTERED",
  "marker": "${VALIDATION_MARKER}",
  "verified_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF_STATE

echo
echo "[OK] Sybase Splunk registration validated end-to-end"
