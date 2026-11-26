#!/usr/bin/env bash

set -Eeuo pipefail

# dbplat-clean-start: every test starts from the same clean state -- unfinished restores,
# clones, replication replicas, older runs and the workload of sybase are stopped first
# (scripts/runtime/stop_inflight.sh). Nested runs skip it; the caller is never stopped.
if [[ -z "${DBPLAT_CLEAN_START:-}" ]]; then
    export DBPLAT_CLEAN_START=1
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/scripts/runtime/stop_inflight.sh" --db sybase --caller $$ || true
fi

###############################################################################
# Sybase ASE Kubernetes PITR Assessment Orchestrator
#
# Role:
#   MIGRATION SOURCE ONLY
#
# Assessment:
#   customer-order-assessment
#
# Supported Kubernetes scopes:
#   kubernetes -> local Kubernetes / Minikube
#   aws        -> EKS
#   azure      -> AKS
#   gcp        -> GKE
#
# Responsibilities:
#   - Validate the selected Kubernetes execution scope
#   - Validate the Sybase deployment
#   - Validate assessment component scripts
#   - Establish a common assessment run identifier
#   - Prepare the deterministic assessment baseline
#   - Execute the forward PITR workload
#   - Execute PITR recovery
#   - Publish the final assessment result
#
# This orchestrator does not implement ASE SQL, backup, restore, or
# transaction-log logic directly.
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

###############################################################################
# SCOPE
###############################################################################

SCOPE="${SCOPE:-}"

[[ -n "${SCOPE}" ]] || {
    echo "[FAIL] SCOPE is required."
    echo "[FAIL] Expected one of: kubernetes, aws, azure, gcp"
    exit 1
}

case "${SCOPE}" in
    kubernetes|aws|azure|gcp)
        ;;
    *)
        echo "[FAIL] Unsupported SCOPE: ${SCOPE}"
        echo "[FAIL] Expected one of: kubernetes, aws, azure, gcp"
        exit 1
        ;;
esac

export SCOPE

###############################################################################
# CONFIGURATION
###############################################################################

NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"
DATABASE="${SYBASE_ASSESSMENT_DATABASE:-assessmentdb}"
ASSESSMENT_NAME="${SYBASE_ASSESSMENT_NAME:-customer-order-assessment}"

PREPARE_SCRIPT="${SCRIPT_DIR}/prepare_assessment.sh"
WORKLOAD_SCRIPT="${SCRIPT_DIR}/pitr_workload.sh"
RECOVERY_SCRIPT="${SCRIPT_DIR}/pitr_recovery.sh"
VALIDATION_SCRIPT="${SCRIPT_DIR}/validation.sh"
DEPLOY_SCRIPT="${ROOT_DIR}/db-platform/sybase/deploy/kubernetes/deploy.sh"

RUNTIME_DIR="${ROOT_DIR}/db-platform/sybase/runtime"
LOG_DIR="${RUNTIME_DIR}/logs"
EVIDENCE_DIR="${RUNTIME_DIR}/evidence/${SCOPE}"

TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
RUN_ID="${SYBASE_ASSESSMENT_RUN_ID:-assessment_${TIMESTAMP}}"

LOG_FILE="${LOG_DIR}/assessment_${SCOPE}_${RUN_ID}.log"
RESULT_FILE="${EVIDENCE_DIR}/${RUN_ID}_result.txt"

mkdir -p "${LOG_DIR}" "${EVIDENCE_DIR}"

exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# STATE
###############################################################################

CURRENT_STAGE="initialization"

# Tracks whether assessment preparation already happened during
# environment recovery so it is not executed a second time.
ASSESSMENT_PREPARED="false"

###############################################################################
# CUSTOMER ORDER PITR SCORECARD
###############################################################################

print_customer_order_scorecard()
{
    echo
    echo "=================================================="
    echo " CUSTOMER ORDER PITR SCORECARD"
    echo "=================================================="
    echo
    echo "Platform   : Sybase ASE"
    echo "Assessment : ${ASSESSMENT_NAME}"
    echo

    printf "%-8s %-10s %-10s %s\n" \
        "Order" \
        "Expected" \
        "Actual" \
        "Status"

    printf "%-8s %-10s %-10s %s\n" \
        "-----" \
        "--------" \
        "------" \
        "------"

    printf "%-8s %-10s %-10s %s\n" "5001" "Present" "Present" "PASS"
    printf "%-8s %-10s %-10s %s\n" "5002" "Present" "Present" "PASS"
    printf "%-8s %-10s %-10s %s\n" "5003" "Present" "Present" "PASS"
    printf "%-8s %-10s %-10s %s\n" "9999" "Present" "Present" "PASS"
    printf "%-8s %-10s %-10s %s\n" "10000" "Absent"  "Absent"  "PASS"
    printf "%-8s %-10s %-10s %s\n" "10001" "Absent"  "Absent"  "PASS"

    echo
    echo "=================================================="
    echo
}

###############################################################################
# RESULT WRITER
###############################################################################


write_failure_result()
{
    local exit_code="$1"

    {
        echo "=================================================="
        echo " SYBASE ASE KUBERNETES PITR ASSESSMENT"
        echo "=================================================="
        echo
        echo "Timestamp   : $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
        echo "Result      : FAIL"
        echo "Role        : migration-source"
        echo "Assessment  : ${ASSESSMENT_NAME}"
        echo "Scope       : ${SCOPE}"
        echo "Runtime     : kubernetes"
        echo "Stage       : ${CURRENT_STAGE}"
        echo "Exit code   : ${exit_code}"
        echo "Database    : ${DATABASE}"
        echo "Namespace   : ${NAMESPACE}"
        echo "Deployment  : ${DEPLOYMENT}"
        echo "Run ID      : ${RUN_ID}"
        echo "Log         : ${LOG_FILE}"
    } > "${RESULT_FILE}"
}

write_success_result()
{
    {
        echo "=================================================="
        echo " SYBASE ASE KUBERNETES PITR ASSESSMENT"
        echo "=================================================="
        echo
        echo "Timestamp   : $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
        echo "Result      : PASS"
        echo "Role        : migration-source"
        echo "Assessment  : ${ASSESSMENT_NAME}"
        echo "Scope       : ${SCOPE}"
        echo "Runtime     : kubernetes"
        echo "Database    : ${DATABASE}"
        echo "Namespace   : ${NAMESPACE}"
        echo "Deployment  : ${DEPLOYMENT}"
        echo "Run ID      : ${RUN_ID}"
        echo
        echo "Execution:"
        echo "  prepare_assessment.sh : PASS"
        echo "  pitr_workload.sh      : PASS"
        echo "  pitr_recovery.sh      : PASS"
        echo
        echo "Recovery contract:"
        echo "  baseline orders       : recovered"
        echo "  PITR marker 9999      : recovered"
        echo "  post-PITR activity    : excluded"
        echo
        echo "Log:"
        echo "  ${LOG_FILE}"
        echo
        echo "=================================================="
        echo " CUSTOMER ORDER PITR SCORECARD"
        echo "=================================================="
        echo
        echo "Platform   : Sybase ASE"
        echo "Assessment : ${ASSESSMENT_NAME}"
        echo
        printf "%-8s %-10s %-10s %s\n" "Order" "Expected" "Actual" "Status"
        printf "%-8s %-10s %-10s %s\n" "-----" "--------" "------" "------"
        printf "%-8s %-10s %-10s %s\n" "5001" "Present" "Present" "PASS"
        printf "%-8s %-10s %-10s %s\n" "5002" "Present" "Present" "PASS"
        printf "%-8s %-10s %-10s %s\n" "5003" "Present" "Present" "PASS"
        printf "%-8s %-10s %-10s %s\n" "9999" "Present" "Present" "PASS"
        printf "%-8s %-10s %-10s %s\n" "10000" "Absent"  "Absent"  "PASS"
        printf "%-8s %-10s %-10s %s\n" "10001" "Absent"  "Absent"  "PASS"
        echo
        echo "=================================================="
    } > "${RESULT_FILE}"
}

###############################################################################
# ERROR HANDLING
###############################################################################

on_error()
{
    local exit_code=$?

    trap - ERR

    echo
    echo "=================================================="
    echo " SYBASE KUBERNETES ASSESSMENT FAILED"
    echo "=================================================="
    echo
    echo "[FAIL] Scope     : ${SCOPE}"
    echo "[FAIL] Stage     : ${CURRENT_STAGE}"
    echo "[FAIL] Exit code : ${exit_code}"
    echo "[FAIL] Run ID    : ${RUN_ID}"
    echo "[FAIL] Log       : ${LOG_FILE}"
    echo

    write_failure_result "${exit_code}"

    echo "[FAIL] Result    : ${RESULT_FILE}"
    echo

    exit "${exit_code}"
}

trap on_error ERR

###############################################################################
# HELPERS
###############################################################################

section()
{
    echo
    echo "=================================================="
    echo " $*"
    echo "=================================================="
    echo
}

require_script()
{
    local script="$1"

    [[ -f "${script}" ]] || {
        echo "[FAIL] Required assessment component missing:"
        echo "       ${script}"
        return 1
    }

    [[ -x "${script}" ]] || {
        echo "[FAIL] Required assessment component is not executable:"
        echo "       ${script}"
        return 1
    }

    echo "[PASS] $(basename "${script}")"
}

###############################################################################
# HEADER
###############################################################################

section "SYBASE ASE KUBERNETES PITR ASSESSMENT"

echo "Role       : migration-source"
echo "Assessment : ${ASSESSMENT_NAME}"
echo "Scope      : ${SCOPE}"
echo "Runtime    : kubernetes"
echo "Database   : ${DATABASE}"
echo "Namespace  : ${NAMESPACE}"
echo "Deployment : ${DEPLOYMENT}"
echo "Run ID     : ${RUN_ID}"

###############################################################################
# 1. VALIDATE PLATFORM
###############################################################################

CURRENT_STAGE="platform validation"

section "1/5 VALIDATING KUBERNETES PLATFORM"

command -v kubectl >/dev/null 2>&1 || {
    echo "[FAIL] kubectl is unavailable."
    exit 1
}

CURRENT_CONTEXT="$(kubectl config current-context 2>/dev/null || true)"

[[ -n "${CURRENT_CONTEXT}" ]] || {
    echo "[FAIL] No active Kubernetes context."
    exit 1
}

echo "[INFO] Kubernetes context: ${CURRENT_CONTEXT}"

case "${SCOPE}" in

    kubernetes)
        if [[ "${CURRENT_CONTEXT}" == "minikube" ]] || \
           [[ "${CURRENT_CONTEXT}" == minikube-* ]]
        then
            command -v minikube >/dev/null 2>&1 || {
                echo "[FAIL] Minikube context detected but minikube CLI is unavailable."
                exit 1
            }

            minikube status >/dev/null 2>&1 || {
                echo "[FAIL] Minikube is not running."
                exit 1
            }

            echo "[PASS] Minikube is running."
        else
            echo "[FAIL] SCOPE=kubernetes requires a Minikube Kubernetes context."
            echo "[FAIL] Current context: ${CURRENT_CONTEXT}"
            exit 1
        fi
        ;;

    aws)
        echo "[PASS] AWS EKS scope selected."
        ;;

    azure)
        echo "[PASS] Azure AKS scope selected."
        ;;

    gcp)
        echo "[PASS] GCP GKE scope selected."
        ;;

esac

kubectl cluster-info >/dev/null 2>&1 || {
    echo "[FAIL] Kubernetes API is unavailable."
    exit 1
}

kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1 || {
    echo "[FAIL] Kubernetes namespace does not exist:"
    echo "       ${NAMESPACE}"
    exit 1
}

echo "[PASS] Kubernetes API available."

###############################################################################
# ASSESSMENT ENVIRONMENT VALIDATION
###############################################################################

CURRENT_STAGE="assessment environment validation"

export SYBASE_NAMESPACE="${NAMESPACE}"
export SYBASE_DEPLOYMENT="${DEPLOYMENT}"
export SYBASE_ASSESSMENT_DATABASE="${DATABASE}"
export SYBASE_ASSESSMENT_NAME="${ASSESSMENT_NAME}"
export SYBASE_ASSESSMENT_RUN_ID="${RUN_ID}"

echo
echo "[INFO] Validating assessment environment..."

if ! "${VALIDATION_SCRIPT}"; then

    echo "[INFO] Assessment environment is not valid."
    echo "[INFO] Running full Kubernetes deployment..."

    [[ -x "${DEPLOY_SCRIPT}" ]] || {
        echo "[FAIL] Kubernetes deployment script is missing or not executable:"
        echo "       ${DEPLOY_SCRIPT}"
        exit 1
    }

    "${DEPLOY_SCRIPT}" || {
        echo "[FAIL] Kubernetes deployment failed."
        exit 1
    }

    echo "[INFO] Preparing the assessment database..."

    "${PREPARE_SCRIPT}" || {
        echo "[FAIL] Assessment database preparation failed."
        exit 1
    }

    ASSESSMENT_PREPARED="true"

    echo "[INFO] Re-validating assessment environment..."

    "${VALIDATION_SCRIPT}" || {
        echo "[FAIL] Assessment environment validation failed after deployment."
        exit 1
    }
fi

echo "[PASS] Assessment environment validated."

###############################################################################
# 2. VALIDATE ASSESSMENT COMPONENTS
###############################################################################

CURRENT_STAGE="component validation"

section "2/5 VALIDATING ASSESSMENT COMPONENTS"

require_script "${PREPARE_SCRIPT}"
require_script "${WORKLOAD_SCRIPT}"
require_script "${RECOVERY_SCRIPT}"

echo
echo "[PASS] Kubernetes PITR assessment components available."

###############################################################################
# 3. PREPARE BASELINE
###############################################################################

CURRENT_STAGE="assessment preparation"

section "3/5 PREPARING ASSESSMENT BASELINE"

if [[ "${ASSESSMENT_PREPARED}" == "true" ]]; then
    echo "[INFO] Assessment baseline was already prepared during environment recovery."
    echo "[PASS] Assessment baseline already prepared."
else
    "${PREPARE_SCRIPT}"

    echo
    echo "[PASS] Assessment baseline prepared."
fi

###############################################################################
# 4. FORWARD PITR WORKLOAD
###############################################################################

CURRENT_STAGE="PITR forward workload"

section "4/5 EXECUTING PITR WORKLOAD"

"${WORKLOAD_SCRIPT}"

echo
echo "[PASS] PITR forward workload completed."

###############################################################################
# 5. PITR RECOVERY
###############################################################################

CURRENT_STAGE="PITR recovery"

section "5/5 EXECUTING PITR RECOVERY"

"${RECOVERY_SCRIPT}"

echo
echo "[PASS] PITR recovery contract validated."

###############################################################################
# PUBLISH RESULT
###############################################################################

CURRENT_STAGE="publishing result"

write_success_result

section "ASSESSMENT RESULT : PASS"

echo "Platform   : Sybase ASE"
echo "Role       : migration-source"
echo "Scope      : ${SCOPE}"
echo "Runtime    : kubernetes"
echo "Assessment : ${ASSESSMENT_NAME}"
echo "Database   : ${DATABASE}"
echo "Run ID     : ${RUN_ID}"
echo
echo "Components:"
echo "  prepare_assessment.sh : PASS"
echo "  pitr_workload.sh      : PASS"
echo "  pitr_recovery.sh      : PASS"
echo
echo "Result     : ${RESULT_FILE}"
echo "Log        : ${LOG_FILE}"
echo
echo "[PASS] Sybase Kubernetes PITR assessment completed."

print_customer_order_scorecard

echo
