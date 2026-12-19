#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Sybase ASE Kubernetes Assessment Validation
#
# Purpose:
#   Validate that the Kubernetes Sybase deployment is available and that
#   the assessment database exists.
#
# Used by:
#   assessment/kubernetes/run_assessment.sh
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SYBASE_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

ASSESSMENT_ENV="${SYBASE_ROOT}/assessment/assessment.env"

if [[ -f "${ASSESSMENT_ENV}" ]]; then
    # shellcheck disable=SC1090
    source "${ASSESSMENT_ENV}"
fi

###############################################################################
# CONFIGURATION
###############################################################################

NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"
DATABASE="${SYBASE_ASSESSMENT_DATABASE:-assessmentdb}"
# ASE login: from the environment when set, otherwise from Secret
# platform-sybase-credentials (db-platform/sybase/common/ase_login.sh).
# No password is written here.
SYBASE_PASSWORD="${SYBASE_PASSWORD:-${SYBASE_SA_PASSWORD:-}}"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../common" && pwd)/ase_login.sh"
dbplat_ase_login || exit 1
PASSWORD="${SYBASE_PASSWORD}"

###############################################################################
# VALIDATE KUBERNETES
###############################################################################

command -v kubectl >/dev/null 2>&1 || {
    echo "[FAIL] kubectl is not available."
    exit 1
}

kubectl cluster-info >/dev/null 2>&1 || {
    echo "[FAIL] Kubernetes API is unavailable."
    exit 1
}

kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1 || {
    echo "[FAIL] Kubernetes namespace does not exist: ${NAMESPACE}"
    exit 1
}

kubectl get deployment "${DEPLOYMENT}" \
    -n "${NAMESPACE}" \
    >/dev/null 2>&1 || {
        echo "[FAIL] Sybase deployment does not exist: ${DEPLOYMENT}"
        exit 1
    }

###############################################################################
# VALIDATE DEPLOYMENT
###############################################################################

kubectl wait \
    --for=condition=Available \
    "deployment/${DEPLOYMENT}" \
    -n "${NAMESPACE}" \
    --timeout=120s \
    >/dev/null 2>&1 || {
        echo "[FAIL] Sybase deployment is not available."
        exit 1
    }

###############################################################################
# VALIDATE ASE
###############################################################################

RESULT="$(
    {
        # dbplat-ase-stdin-login: the password is the first line on stdin, then the SQL.
        printf '%s\n' "${PASSWORD}"
        printf "use master\ngo\nset nocount on\ngo\nselect count(*) from sysdatabases where name='%s'\ngo\n" \
            "${DATABASE}"
    } |
    kubectl exec \
        -i \
        -n "${NAMESPACE}" \
        "deployment/${DEPLOYMENT}" \
        -c sybase \
        -- \
        bash -lc "
            su - sybase -c '
                IFS= read -r ase_pw
                source /opt/sap/SYBASE.sh
                LANG=C LC_ALL=C isql -S SYBASE -Usa -P\"\${ase_pw}\"
            '
        " 2>/dev/null |
    awk '
        /^[[:space:]]*[0-9]+[[:space:]]*$/ {
            value=$1
        }
        END {
            if (value != "")
                print value
        }
    ' |
    tail -1
)"

###############################################################################
# RESULT
###############################################################################

if [[ "${RESULT}" != "1" ]]; then
    echo "[FAIL] Assessment database does not exist: ${DATABASE}"
    exit 1
fi

echo "[PASS] Kubernetes platform is available."
echo "[PASS] Sybase deployment is available."
echo "[PASS] Assessment database exists: ${DATABASE}"

exit 0
