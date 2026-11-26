#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# SAP ASE Kubernetes Assessment SQL Executor
#
# Usage:
#   execute_sql.sh <sql-file> [evidence-file]
#
# Responsibilities:
#   - Discover the active ASE Kubernetes Pod
#   - Copy SQL into the Pod
#   - Execute SQL using isql
#   - Detect ASE server errors
#   - Optionally persist assessment evidence
#
# Properties:
#   - Kubernetes-native
#   - No Docker dependency
#   - No Ansible dependency
#   - Safe for repeated assessment execution
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

###############################################################################
# ARGUMENTS
###############################################################################

SQL_FILE="${1:?SQL file required}"
EVIDENCE_FILE="${2:-}"

[[ -f "${SQL_FILE}" ]] || {
    echo "[FAIL] SQL file does not exist:"
    echo "       ${SQL_FILE}"
    exit 1
}

SQL_FILE="$(
    cd "$(dirname "${SQL_FILE}")"
    printf '%s/%s\n' "$(pwd)" "$(basename "${SQL_FILE}")"
)"

SQL_NAME="$(basename "${SQL_FILE}")"

###############################################################################
# CONFIGURATION
###############################################################################

NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"

SYBASE_SERVER="${SYBASE_SERVER:-SYBASE}"
SYBASE_USER="${SYBASE_USER:-sa}"
# ASE login: from the environment when set, otherwise from Secret
# platform-sybase-credentials (db-platform/sybase/common/ase_login.sh).
# No password is written here.
SYBASE_PASSWORD="${SYBASE_PASSWORD:-}"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../common" && pwd)/ase_login.sh"
dbplat_ase_login || exit 1
SYBASE_PROFILE="${SYBASE_PROFILE:-/opt/sap/SYBASE.sh}"

DATABASE="${SYBASE_ASSESSMENT_DATABASE:-assessmentdb}"

###############################################################################
# RUNTIME
###############################################################################

ASSESSMENT_RUNTIME_DIR="${SYBASE_ASSESSMENT_RUNTIME_DIR:-${ROOT_DIR}/db-platform/sybase/runtime/assessment}"

EVIDENCE_DIR="${ASSESSMENT_RUNTIME_DIR}/evidence"

mkdir -p "${ASSESSMENT_RUNTIME_DIR}"
mkdir -p "${EVIDENCE_DIR}"

REMOTE_SQL="/tmp/platform-assessment-${SQL_NAME}"

###############################################################################
# HELPERS
###############################################################################

fail()
{
    echo
    echo "[FAIL] $*" >&2
    exit 1
}

cleanup()
{
    if [[ -n "${POD:-}" ]]
    then
        kubectl exec \
            -n "${NAMESPACE}" \
            "${POD}" \
            -c sybase \
            -- \
            rm -f "${REMOTE_SQL}" \
            >/dev/null 2>&1 || true
    fi
}

trap cleanup EXIT

###############################################################################
# PREREQUISITES
###############################################################################

command -v kubectl >/dev/null 2>&1 || {
    fail "kubectl is unavailable."
}

kubectl cluster-info >/dev/null 2>&1 || {
    fail "Kubernetes API is unavailable."
}

###############################################################################
# DISCOVER ASE POD
###############################################################################

POD="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l app.kubernetes.io/instance="${DEPLOYMENT}" \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

[[ -n "${POD}" ]] || {
    fail "No running Sybase Pod discovered."
}

kubectl wait \
    --for=condition=Ready \
    pod/"${POD}" \
    -n "${NAMESPACE}" \
    --timeout=120s \
    >/dev/null

###############################################################################
# COPY SQL
###############################################################################

kubectl cp \
    "${SQL_FILE}" \
    "${NAMESPACE}/${POD}:${REMOTE_SQL}" \
    -c sybase

kubectl exec \
    -n "${NAMESPACE}" \
    "${POD}" \
    -c sybase \
    -- \
    chown sybase:sybase "${REMOTE_SQL}"

kubectl exec \
    -n "${NAMESPACE}" \
    "${POD}" \
    -c sybase \
    -- \
    chmod 600 "${REMOTE_SQL}"

###############################################################################
# EXECUTE SQL
###############################################################################

set +e

OUTPUT="$(
    printf '%s\n' "${SYBASE_PASSWORD}" |
    kubectl exec -i \
        -n "${NAMESPACE}" \
        "${POD}" \
        -c sybase \
        -- \
        bash -c "
IFS= read -r ase_pw
set -o pipefail

printf '%s\n' \"\${ase_pw}\" | su - sybase -c '
IFS= read -r ase_pw
export LANG=C
export LC_ALL=C
export INCLUDE=\"\${INCLUDE:-}\"
export LIB=\"\${LIB:-}\"
export LD_LIBRARY_PATH=\"\${LD_LIBRARY_PATH:-}\"

source ${SYBASE_PROFILE} >/dev/null 2>&1

/opt/sap/OCS-16_1/bin/isql \
    -b \
    -w200 \
    -U${SYBASE_USER} \
    -P\"\${ase_pw}\" \
    -S${SYBASE_SERVER} \
    -D${DATABASE} \
    -i ${REMOTE_SQL}
'
" 2>&1
)"

RC=$?

set -e

printf '%s\n' "${OUTPUT}"

###############################################################################
# TRANSPORT VALIDATION
###############################################################################

if (( RC != 0 ))
then
    fail "isql execution failed with exit code ${RC}."
fi

###############################################################################
# ASE ERROR VALIDATION
###############################################################################

if printf '%s\n' "${OUTPUT}" |
    grep -Eq '^Msg [0-9]+, Level (1[1-9]|[2-9][0-9]), State '
then
    fail "ASE reported a server error."
fi

###############################################################################
# EVIDENCE
###############################################################################

if [[ -n "${EVIDENCE_FILE}" ]]
then
    EVIDENCE_PATH="${EVIDENCE_DIR}/${EVIDENCE_FILE}"

    {
        echo "=================================================="
        echo "${SQL_NAME}"
        echo "=================================================="
        echo
        echo "Provider  : kubernetes"
        echo "Namespace : ${NAMESPACE}"
        echo "Pod       : ${POD}"
        echo "Database  : ${DATABASE}"
        echo
        printf '%s\n' "${OUTPUT}"
        echo
    } > "${EVIDENCE_PATH}"

    echo
    echo "Evidence Written:"
    echo "${EVIDENCE_PATH}"
fi

###############################################################################
# SUCCESS
###############################################################################

echo
echo "[PASS] SQL execution completed: ${SQL_NAME}"
