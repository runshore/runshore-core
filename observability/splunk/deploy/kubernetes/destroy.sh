#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Paths
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

cd "${ROOT_DIR}"

PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
SPLUNK_ENV="${ROOT_DIR}/shared/env/splunk.env"

###############################################################################
# Environment
###############################################################################

[[ -f "${PLATFORM_ENV}" ]] && source "${PLATFORM_ENV}"

[[ -f "${SPLUNK_ENV}" ]] || {
    echo "[ERROR] Splunk environment missing: ${SPLUNK_ENV}"
    exit 1
}

source "${SPLUNK_ENV}"

###############################################################################
# Configuration
###############################################################################

SPLUNK_NAMESPACE="${SPLUNK_NAMESPACE:-splunk}"
SPLUNK_OPERATOR_NAMESPACE="${SPLUNK_OPERATOR_NAMESPACE:-splunk-operator}"
SPLUNK_STANDALONE_NAME="${SPLUNK_STANDALONE_NAME:-s1}"

SPLUNK_OPERATOR_DEPLOYMENT="${SPLUNK_OPERATOR_DEPLOYMENT:-splunk-operator-controller-manager}"
SPLUNK_STANDALONE_CRD="${SPLUNK_STANDALONE_CRD:-standalones.enterprise.splunk.com}"

SPLUNK_LICENSE_CONFIGMAP="${SPLUNK_LICENSE_CONFIGMAP:-splunk-licenses}"

REQUEST_TIMEOUT="${KUBECTL_REQUEST_TIMEOUT:-10s}"

###############################################################################
# Splunk Web access
###############################################################################

SPLUNK_WEB_SERVICE="${SPLUNK_WEB_SERVICE:-splunk-s1-standalone-service}"
SPLUNK_WEB_SERVICE_PORT="${SPLUNK_WEB_SERVICE_PORT:-8000}"
SPLUNK_WEB_LOCAL_PORT="${SPLUNK_WEB_LOCAL_PORT:-18000}"

SPLUNK_STATE_DIR="${ROOT_DIR}/shared/state/splunk"
SPLUNK_WEB_PID_FILE="${SPLUNK_STATE_DIR}/web-port-forward.pid"
SPLUNK_WEB_LOG_FILE="${SPLUNK_STATE_DIR}/web-port-forward.log"

###############################################################################
# Header
###############################################################################

echo
echo "=================================================="
echo " DESTROY SPLUNK ENTERPRISE"
echo "=================================================="
echo
echo "Namespace          : ${SPLUNK_NAMESPACE}"
echo "Standalone         : ${SPLUNK_STANDALONE_NAME}"
echo "Operator namespace : ${SPLUNK_OPERATOR_NAMESPACE}"
echo "Web access         : localhost:${SPLUNK_WEB_LOCAL_PORT}"
echo

###############################################################################
# STEP 1 — Stop Splunk Web access
###############################################################################

stop_splunk_web_access() {
    echo "[STEP 1] Stop Splunk Web access"

    # >>> dbplat-splunk-web-known >>>
    # Platform-owned web access with no PID file (a Splunk port-forward started again after a
    # restart, or the Linux test machine's web relay) only ever points at this Splunk: stop it
    # here, so the port check below sees only genuinely unrelated processes. Matched from the
    # start of the command line only (the process IS kubectl/the relay, not a shell mentioning it).
    _dbplat_known="$( { pgrep -f '^([^ ]*/)?kubectl port-forward .*svc/splunk-[A-Za-z0-9-]*-standalone-service'; pgrep -f '^([^ ]*/)?python3[^ ]* [^ ]*dbplat_splunk_web_(relay|fwd)\.py'; } 2>/dev/null || true )"
    if [[ -n "${_dbplat_known//[[:space:]]/}" ]]; then
        echo "[INFO] Stopping platform Splunk Web access without a PID file: $(echo ${_dbplat_known})"
        kill ${_dbplat_known} 2>/dev/null || true
        sleep 2
    fi
    unset _dbplat_known
    # <<< dbplat-splunk-web-known <<<
    local stopped=false

    ###########################################################################
    # Managed PID
    ###########################################################################

    if [[ -f "${SPLUNK_WEB_PID_FILE}" ]]
    then
        local pid
        pid="$(cat "${SPLUNK_WEB_PID_FILE}" 2>/dev/null || true)"

        if [[ -n "${pid}" ]] &&
           kill -0 "${pid}" 2>/dev/null
        then
            echo "[INFO] Stopping managed port-forward PID ${pid}"

            kill "${pid}" 2>/dev/null || true

            for _ in {1..20}
            do
                if ! kill -0 "${pid}" 2>/dev/null
                then
                    break
                fi

                sleep 0.25
            done

            if kill -0 "${pid}" 2>/dev/null
            then
                echo "[INFO] Port-forward did not stop gracefully; sending SIGKILL"
                kill -9 "${pid}" 2>/dev/null || true
            fi

            stopped=true
            echo "[OK] Managed Splunk Web port-forward stopped"
        else
            echo "[INFO] Stored Splunk Web PID is no longer running"
        fi

        rm -f "${SPLUNK_WEB_PID_FILE}"
    else
        echo "[INFO] No managed Splunk Web PID file found"
    fi

    ###########################################################################
    # Legacy/manual matching port-forward
    #
    # This protects us from the manual port-forward that existed before the
    # lifecycle was automated.
    ###########################################################################

    local matching_pids=""

    matching_pids="$(
        ps axww |
        awk -v port="${SPLUNK_WEB_LOCAL_PORT}" \
            -v service="${SPLUNK_WEB_SERVICE}" \
            -v service_port="${SPLUNK_WEB_SERVICE_PORT}" '
            $0 ~ /kubectl[[:space:]]+port-forward/ &&
            $0 ~ service &&
            $0 ~ port ":" service_port {
                print $1
            }
        ' |
        sort -u
    )"

    if [[ -n "${matching_pids}" ]]
    then
        echo "[INFO] Matching legacy/manual Splunk Web port-forward detected"

        while IFS= read -r pid
        do
            [[ -n "${pid}" ]] || continue

            if [[ "${pid}" == "$$" ]]
            then
                continue
            fi

            kill "${pid}" 2>/dev/null || true
            echo "[OK] Stopped matching port-forward PID ${pid}"
            stopped=true
        done <<< "${matching_pids}"
    fi

    ###########################################################################
    # Verify port release
    ###########################################################################

    sleep 1

    local listening_pids=""

    listening_pids="$(
        lsof -nP -iTCP:"${SPLUNK_WEB_LOCAL_PORT}" -sTCP:LISTEN -t 2>/dev/null |
        sort -u || true
    )"

    if [[ -n "${listening_pids}" ]]
    then
        echo "[ERROR] Port ${SPLUNK_WEB_LOCAL_PORT} is still in use"
        echo "[INFO] Listening process(es): ${listening_pids}"
        echo "[INFO] Destroy will not kill unrelated processes."
        return 1
    fi

    if [[ "${stopped}" == "true" ]]
    then
        echo "[OK] Splunk Web port ${SPLUNK_WEB_LOCAL_PORT} released"
    else
        echo "[OK] No Splunk Web port-forward required cleanup"
    fi

    rm -f "${SPLUNK_WEB_LOG_FILE}"
}

stop_splunk_web_access
# dbplat-workload-feed: stop sending workload progress to this Splunk
bash "${ROOT_DIR}/observability/splunk/lib/workload_feed.sh" stop || true

###############################################################################
# STEP 2 — Validate Kubernetes prerequisites
###############################################################################

echo
echo "[STEP 2] Validate prerequisites"

command -v kubectl >/dev/null 2>&1 || {
    echo "[ERROR] kubectl unavailable"
    exit 1
}

kubectl get --raw='/readyz' \
    --request-timeout="${REQUEST_TIMEOUT}" \
    >/dev/null

echo "[OK] Kubernetes API reachable"

###############################################################################
# STEP 3 — Remove Standalone
###############################################################################

echo
echo "[STEP 3] Remove Splunk Standalone"

if kubectl get standalone "${SPLUNK_STANDALONE_NAME}" \
    -n "${SPLUNK_NAMESPACE}" \
    >/dev/null 2>&1
then
    kubectl delete standalone "${SPLUNK_STANDALONE_NAME}" \
        -n "${SPLUNK_NAMESPACE}" \
        --wait=true

    echo "[OK] Standalone/${SPLUNK_STANDALONE_NAME} deleted"
else
    echo "[OK] Standalone/${SPLUNK_STANDALONE_NAME} not present"
fi

###############################################################################
# STEP 4 — Remove Splunk namespace
###############################################################################

echo
echo "[STEP 4] Remove Splunk namespace"

if kubectl get namespace "${SPLUNK_NAMESPACE}" \
    >/dev/null 2>&1
then
    kubectl delete namespace "${SPLUNK_NAMESPACE}" \
        --wait=true

    echo "[OK] Namespace/${SPLUNK_NAMESPACE} deleted"
else
    echo "[OK] Namespace/${SPLUNK_NAMESPACE} not present"
fi

###############################################################################
# STEP 5 — Remove Splunk Operator
###############################################################################

echo
echo "[STEP 5] Remove Splunk Operator"

if kubectl get deployment "${SPLUNK_OPERATOR_DEPLOYMENT}" \
    -n "${SPLUNK_OPERATOR_NAMESPACE}" \
    >/dev/null 2>&1
then
    kubectl delete deployment "${SPLUNK_OPERATOR_DEPLOYMENT}" \
        -n "${SPLUNK_OPERATOR_NAMESPACE}" \
        --wait=true

    echo "[OK] Operator deployment deleted"
else
    echo "[OK] Operator deployment not present"
fi

###############################################################################
# STEP 6 — Remove Operator namespace
###############################################################################

echo
echo "[STEP 6] Remove Operator namespace"

if kubectl get namespace "${SPLUNK_OPERATOR_NAMESPACE}" \
    >/dev/null 2>&1
then
    kubectl delete namespace "${SPLUNK_OPERATOR_NAMESPACE}" \
        --wait=true

    echo "[OK] Namespace/${SPLUNK_OPERATOR_NAMESPACE} deleted"
else
    echo "[OK] Operator namespace not present"
fi

###############################################################################
# STEP 7 — Remove cluster-scoped Splunk resources
###############################################################################

echo
echo "[STEP 7] Remove Splunk Operator cluster resources"

CRDS="$(
    kubectl get crd \
        -o name |
    grep 'enterprise.splunk.com' || true
)"

if [[ -n "${CRDS}" ]]
then
    echo "[INFO] Removing Splunk Operator CRDs"

    while IFS= read -r crd
    do
        [[ -n "${crd}" ]] || continue

        kubectl delete "${crd}" \
            --wait=true \
            --ignore-not-found=true
    done <<< "${CRDS}"

    echo "[OK] Splunk Operator CRDs removed"
else
    echo "[OK] No Splunk Operator CRDs present"
fi

###############################################################################
# STEP 8 — Remove local access state
###############################################################################

echo
echo "[STEP 8] Remove Splunk local access state"

if [[ -d "${SPLUNK_STATE_DIR}" ]]
then
    rm -rf "${SPLUNK_STATE_DIR}"
    echo "[OK] Splunk local access state removed"
else
    echo "[OK] Splunk local access state not present"
fi

###############################################################################
# STEP 9 — Verify teardown
###############################################################################

echo
echo "[STEP 9] Validate teardown"

if kubectl get namespace "${SPLUNK_NAMESPACE}" \
    >/dev/null 2>&1
then
    echo "[ERROR] Splunk namespace still exists"
    exit 1
fi

if kubectl get namespace "${SPLUNK_OPERATOR_NAMESPACE}" \
    >/dev/null 2>&1
then
    echo "[ERROR] Splunk Operator namespace still exists"
    exit 1
fi

if kubectl get deployment "${SPLUNK_OPERATOR_DEPLOYMENT}" \
    -n "${SPLUNK_OPERATOR_NAMESPACE}" \
    >/dev/null 2>&1
then
    echo "[ERROR] Splunk Operator deployment still exists"
    exit 1
fi

if kubectl get crd "${SPLUNK_STANDALONE_CRD}" \
    >/dev/null 2>&1
then
    echo "[ERROR] Splunk Standalone CRD still exists"
    exit 1
fi

if lsof -nP -iTCP:"${SPLUNK_WEB_LOCAL_PORT}" -sTCP:LISTEN \
    >/dev/null 2>&1
then
    echo "[ERROR] Port ${SPLUNK_WEB_LOCAL_PORT} is still listening"
    exit 1
fi

echo "[OK] Splunk resources removed"
echo "[OK] Splunk Web access removed"
echo "[OK] Port ${SPLUNK_WEB_LOCAL_PORT} released"

###############################################################################
# Complete
###############################################################################

echo
echo "=================================================="
echo " SPLUNK ENTERPRISE DESTROY COMPLETE"
echo "=================================================="
echo
