#!/usr/bin/env bash

set -Eeuo pipefail
umask 077

###############################################################################
# RunShore - SAP ASE Java Application SQL Executor
#
# Usage:
#   ./execute_sql.sh <sql-file>
#
# Purpose:
#   Execute SQL files against the dedicated runshore_app database.
#
# Credentials:
#   - Reads ASE administrator username/password from Kubernetes Secret:
#       platform-sybase-credentials
#   - Never prompts for or stores credentials in the repository.
#
# Safety:
#   - Database connection is fixed to runshore_app.
#   - Rejects executable SQL references to assessmentdb.
#   - Rejects USE statements targeting another database.
#   - Uses the existing platform-sybase Deployment.
#   - Uses only the sybase container.
#   - Detects ASE errors using --retserverror and output inspection.
#   - Removes temporary credential-bearing files on exit.
#
# This executor is intended for trusted application SQL files, including
# schema creation, seed data, and schema verification.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DATABASE="runshore_app"

NAMESPACE="sybase"
DEPLOYMENT="platform-sybase"
CONTAINER="sybase"

ADMIN_SECRET="platform-sybase-credentials"

SYBASE_PROFILE="/opt/sap/SYBASE.sh"
ISQL="/opt/sap/OCS-16_1/bin/isql"

TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
RUNTIME_DIR="${SCRIPT_DIR}/runtime/sql-execution"
LOG_FILE="${RUNTIME_DIR}/execute_sql_${TIMESTAMP}.log"

POD=""
WORK_DIR=""
REMOTE_DIR=""
REMOTE_SQL=""
REMOTE_RUNNER=""

ADMIN_USER=""
ADMIN_PASSWORD=""

###############################################################################
# ERROR HANDLING AND CLEANUP
###############################################################################

fail() {
    echo
    echo "[FAIL] $*" >&2
    exit 1
}

cleanup() {
    # Remove the temporary SQL and credential runner from the ASE container.
    if [[ -n "${POD}" && -n "${REMOTE_DIR}" ]]; then
        kubectl exec -n "${NAMESPACE}" "${POD}" \
            -c "${CONTAINER}" -- rm -rf "${REMOTE_DIR}" \
            >/dev/null 2>&1 || true
    fi

    # Remove local temporary files containing administrator credentials.
    if [[ -n "${WORK_DIR}" && -d "${WORK_DIR}" ]]; then
        rm -rf "${WORK_DIR}"
    fi

    unset ADMIN_PASSWORD ADMIN_USER
}

trap cleanup EXIT

###############################################################################
# ARGUMENT AND FILE VALIDATION
###############################################################################

SQL_FILE="${1:-}"

[[ -n "${SQL_FILE}" ]] ||
    fail "Usage: $0 <sql-file>"

[[ -f "${SQL_FILE}" ]] ||
    fail "SQL file does not exist: ${SQL_FILE}"

SQL_FILE="$(
    cd "$(dirname "${SQL_FILE}")"
    printf '%s/%s\n' "$(pwd)" "$(basename "${SQL_FILE}")"
)"

[[ -s "${SQL_FILE}" ]] ||
    fail "SQL file is empty."

SQL_NAME="$(basename "${SQL_FILE}")"

command -v kubectl >/dev/null 2>&1 ||
    fail "kubectl is unavailable."

command -v python3 >/dev/null 2>&1 ||
    fail "python3 is required for SQL safety validation."

command -v base64 >/dev/null 2>&1 ||
    fail "base64 is unavailable."

###############################################################################
# SQL DATABASE SAFETY CHECK
#
# Remove SQL comments before inspecting executable SQL. Reject any active
# reference to assessmentdb and any USE statement other than runshore_app.
###############################################################################

python3 - "${SQL_FILE}" <<'PY'
import pathlib
import re
import sys

path = pathlib.Path(sys.argv[1])
sql = path.read_text()

# Remove block comments and line comments before examining SQL statements.
sql = re.sub(r"/\*.*?\*/", " ", sql, flags=re.S)
sql = re.sub(r"--[^\n]*", " ", sql)

if re.search(r"\bassessmentdb\b", sql, flags=re.I):
    raise SystemExit(
        "[FAIL] SQL contains an executable reference to assessmentdb."
    )

for match in re.finditer(
    r"(?im)^\s*use\s+([A-Za-z0-9_\[\]]+)",
    sql
):
    target = match.group(1).strip("[]").lower()

    if target != "runshore_app":
        raise SystemExit(
            f"[FAIL] SQL attempts to select database {target!r}."
        )

print("[PASS] SQL database safety check.")
PY

###############################################################################
# KUBERNETES CONNECTIVITY AND SECRET VALIDATION
###############################################################################

kubectl cluster-info >/dev/null 2>&1 ||
    fail "Kubernetes API is unavailable."

kubectl get secret "${ADMIN_SECRET}" \
    -n "${NAMESPACE}" >/dev/null 2>&1 ||
    fail "ASE administrator Secret ${ADMIN_SECRET} is missing."

# Decode Secret values locally. They are never printed.
ADMIN_USER="$(
    kubectl get secret "${ADMIN_SECRET}" -n "${NAMESPACE}" \
        -o jsonpath='{.data.username}' | python3 -c 'import base64,sys; sys.stdout.write(base64.b64decode(sys.stdin.buffer.read()).decode())'
)"

ADMIN_PASSWORD="$(
    kubectl get secret "${ADMIN_SECRET}" -n "${NAMESPACE}" \
        -o jsonpath='{.data.password}' | python3 -c 'import base64,sys; sys.stdout.write(base64.b64decode(sys.stdin.buffer.read()).decode())'
)"

[[ -n "${ADMIN_USER}" && -n "${ADMIN_PASSWORD}" ]] ||
    fail "ASE administrator Secret has missing credentials."

###############################################################################
# DISCOVER THE POD USING THE DEPLOYMENT'S ACTUAL SELECTOR
###############################################################################

SELECTOR="$(
    kubectl get deployment "${DEPLOYMENT}" \
        -n "${NAMESPACE}" -o json |
        python3 -c '
import json
import sys

deployment = json.load(sys.stdin)
labels = deployment["spec"]["selector"]["matchLabels"]

if not labels:
    raise SystemExit("Deployment selector is empty")

print(",".join(
    f"{key}={value}" for key, value in sorted(labels.items())
))
'
)" || fail "Could not read the ASE Deployment selector."

POD="$(
    kubectl get pods -n "${NAMESPACE}" \
        -l "${SELECTOR}" \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true
)"

[[ -n "${POD}" ]] ||
    fail "No running ASE pod found."

kubectl wait \
    --for=condition=Ready \
    "pod/${POD}" \
    -n "${NAMESPACE}" \
    --timeout=120s >/dev/null ||
    fail "ASE pod is not Ready."

###############################################################################
# CREATE PRIVATE LOCAL AND REMOTE TEMPORARY DIRECTORIES
###############################################################################

mkdir -p "${RUNTIME_DIR}"
chmod 700 "${RUNTIME_DIR}"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/runshore-sql.XXXXXX")"
chmod 700 "${WORK_DIR}"

REMOTE_DIR="/tmp/runshore-sql-${TIMESTAMP}-$$"
REMOTE_SQL="${REMOTE_DIR}/${SQL_NAME}"
REMOTE_RUNNER="${REMOTE_DIR}/run-isql.sh"

LOCAL_RUNNER="${WORK_DIR}/run-isql.sh"

###############################################################################
# BUILD THE REMOTE ISQL RUNNER
#
# The runner is stored temporarily with restricted permissions. The password
# is not written to the repository or printed to the terminal.
#
# Note: isql receives the password through its -P argument, consistent with
# the existing Sybase deployment tooling. Process-list exposure is a known
# platform security-hardening item, not silently treated as resolved here.
###############################################################################

{
    printf '#!/usr/bin/env bash\n'
    printf 'set -Eeuo pipefail\n'
    printf 'ADMIN_USER=%q\n' "${ADMIN_USER}"
    printf 'ADMIN_PASSWORD=%q\n' "${ADMIN_PASSWORD}"
    printf 'SQL_FILE=%q\n' "${REMOTE_SQL}"

    cat <<'REMOTE'
export LANG=C
export LC_ALL=C
export INCLUDE="${INCLUDE:-}"
export LIB="${LIB:-}"
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}"

source /opt/sap/SYBASE.sh >/dev/null 2>&1

exec /opt/sap/OCS-16_1/bin/isql \
    -b \
    --retserverror \
    -w200 \
    -U"${ADMIN_USER}" \
    -P"${ADMIN_PASSWORD}" \
    -SSYBASE \
    -Drunshore_app \
    -i "${SQL_FILE}"
REMOTE
} > "${LOCAL_RUNNER}"

chmod 600 "${LOCAL_RUNNER}"

###############################################################################
# TRANSFER FILES TO THE EXISTING ASE CONTAINER
###############################################################################

kubectl exec -n "${NAMESPACE}" "${POD}" \
    -c "${CONTAINER}" -- mkdir -m 700 -p "${REMOTE_DIR}" ||
    fail "Could not create the private remote directory."

kubectl cp \
    "${SQL_FILE}" \
    "${NAMESPACE}/${POD}:${REMOTE_SQL}" \
    -c "${CONTAINER}" ||
    fail "Could not transfer SQL file."

kubectl cp \
    "${LOCAL_RUNNER}" \
    "${NAMESPACE}/${POD}:${REMOTE_RUNNER}" \
    -c "${CONTAINER}" ||
    fail "Could not transfer the temporary SQL runner."

kubectl exec -n "${NAMESPACE}" "${POD}" \
    -c "${CONTAINER}" -- \
    chown sybase:sybase "${REMOTE_DIR}" "${REMOTE_SQL}" "${REMOTE_RUNNER}" ||
    fail "Could not set temporary directory and file ownership."

kubectl exec -n "${NAMESPACE}" "${POD}" \
    -c "${CONTAINER}" -- \
    chmod 700 "${REMOTE_DIR}" ||
    fail "Could not secure the remote directory."

kubectl exec -n "${NAMESPACE}" "${POD}" \
    -c "${CONTAINER}" -- \
    chmod 600 "${REMOTE_SQL}" "${REMOTE_RUNNER}" ||
    fail "Could not secure the transferred files."

###############################################################################
# EXECUTE SQL AND CAPTURE REAL OUTPUT
###############################################################################

echo "===== RUNSHORE APPLICATION SQL EXECUTION ====="
echo "SQL file : ${SQL_NAME}"
echo "Database: ${DATABASE}"
echo "Namespace: ${NAMESPACE}"
echo "Pod      : ${POD}"
echo

set +e

kubectl exec -n "${NAMESPACE}" "${POD}" \
    -c "${CONTAINER}" -- \
    su - sybase -c "bash ${REMOTE_RUNNER}" \
    2>&1 | tee "${LOG_FILE}"

PIPE_STATUS=("${PIPESTATUS[@]}")

set -e

KUBECTL_RC="${PIPE_STATUS[0]}"
TEE_RC="${PIPE_STATUS[1]}"

(( TEE_RC == 0 )) ||
    fail "Could not write the SQL execution log."

(( KUBECTL_RC == 0 )) ||
    fail "isql or Kubernetes execution failed with exit code ${KUBECTL_RC}."

###############################################################################
# INDEPENDENT ASE ERROR CHECK
#
# --retserverror returns a failure status for server errors above severity 10.
# This additional check protects against an unexpected successful transport
# result where ASE error text is nevertheless present.
###############################################################################

if grep -Eq '^Msg [0-9]+, Level (1[1-9]|[2-9][0-9])' "${LOG_FILE}"; then
    fail "ASE reported a server error. Review ${LOG_FILE}"
fi

###############################################################################
# SUCCESS
###############################################################################

echo
echo "Log: ${LOG_FILE}"
echo
echo "[PASS] SQL execution completed successfully: ${SQL_NAME}"

