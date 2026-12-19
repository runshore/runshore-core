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
WEB_ACCESS_LIB="${ROOT_DIR}/observability/splunk/lib/web_access.sh"

[[ -f "${PLATFORM_ENV}" ]] && source "${PLATFORM_ENV}"

[[ -f "${SPLUNK_ENV}" ]] || {
    echo "[ERROR] Splunk environment missing: ${SPLUNK_ENV}"
    exit 1
}

source "${SPLUNK_ENV}"

# dbplat-splunk-terms: never accept Splunk's terms on the user's behalf.
# shellcheck disable=SC1091
source "${ROOT_DIR}/platform/lib/splunk_terms.sh"
splunk_terms_require "${ROOT_DIR}" || exit 1

[[ -f "${WEB_ACCESS_LIB}" ]] || {
    echo "[ERROR] Splunk Web access helper missing:"
    echo "        ${WEB_ACCESS_LIB}"
    exit 1
}

# shellcheck disable=SC1090
source "${WEB_ACCESS_LIB}"

###############################################################################
# Configuration
###############################################################################

SPLUNK_NAMESPACE="${SPLUNK_NAMESPACE:-splunk}"
SPLUNK_OPERATOR_NAMESPACE="${SPLUNK_OPERATOR_NAMESPACE:-splunk-operator}"
SPLUNK_OPERATOR_VERSION="${SPLUNK_OPERATOR_VERSION:-3.1.0}"

SPLUNK_STANDALONE_NAME="${SPLUNK_STANDALONE_NAME:-s1}"

SPLUNK_OPERATOR_DEPLOYMENT="${SPLUNK_OPERATOR_DEPLOYMENT:-splunk-operator-controller-manager}"
SPLUNK_STANDALONE_CRD="${SPLUNK_STANDALONE_CRD:-standalones.enterprise.splunk.com}"

SPLUNK_GENERAL_TERMS="${SPLUNK_GENERAL_TERMS:---accept-sgt-current-at-splunk-com}"

REQUEST_TIMEOUT="${KUBECTL_REQUEST_TIMEOUT:-10s}"
READY_TIMEOUT="${SPLUNK_READY_TIMEOUT:-600s}"

SPLUNK_ETC_STORAGE="${SPLUNK_ETC_STORAGE:-10Gi}"
SPLUNK_VAR_STORAGE="${SPLUNK_VAR_STORAGE:-50Gi}"

SPLUNK_WEB_SERVICE="${SPLUNK_WEB_SERVICE:-splunk-s1-standalone-service}"
SPLUNK_WEB_SERVICE_PORT="${SPLUNK_WEB_SERVICE_PORT:-8000}"
SPLUNK_WEB_LOCAL_PORT="${SPLUNK_WEB_LOCAL_PORT:-18000}"
SPLUNK_WEB_PROTOCOL="${SPLUNK_WEB_PROTOCOL:-http}"

SPLUNK_STATE_DIR="${ROOT_DIR}/shared/state/splunk"
SPLUNK_WEB_PID_FILE="${SPLUNK_STATE_DIR}/web-port-forward.pid"
SPLUNK_WEB_LOG_FILE="${SPLUNK_STATE_DIR}/web-port-forward.log"
SPLUNK_WEB_URL="${SPLUNK_WEB_PROTOCOL}://localhost:${SPLUNK_WEB_LOCAL_PORT}/"

SPLUNK_ADMIN_SECRET_NAME=""

splunk_web_forward_init

###############################################################################
# Functions
###############################################################################

discover_splunk_admin_secret() {
    echo
    echo "[INFO] Discovering Splunk Operator-managed admin credential Secret"

    local candidate
    local password
    local status
    local pod

    pod="$(
        kubectl get pods \
            -n "${SPLUNK_NAMESPACE}" \
            -l app.kubernetes.io/instance="splunk-${SPLUNK_STANDALONE_NAME}" \
            -o jsonpath='{.items[?(@.status.phase=="Running")].metadata.name}' |
        awk '{print $1}'
    )"

    if [[ -z "${pod}" ]]; then
        pod="$(
            kubectl get pods -n "${SPLUNK_NAMESPACE}" \
                --field-selector=status.phase=Running \
                -o name |
            grep 'splunk-' |
            head -n1 |
            sed 's#pod/##'
        )"
    fi

    [[ -n "${pod}" ]] || {
        echo "[ERROR] Could not find a running Splunk Pod"
        kubectl get pods -n "${SPLUNK_NAMESPACE}" -o wide || true
        return 1
    }

    while IFS= read -r candidate
    do
        [[ -n "${candidate}" ]] || continue

        password="$(
            kubectl get secret "${candidate}" \
                -n "${SPLUNK_NAMESPACE}" \
                -o jsonpath='{.data.password}' 2>/dev/null |
            base64 --decode 2>/dev/null || true
        )"

        [[ -n "${password}" ]] || continue

        status="$(
            kubectl exec \
                -n "${SPLUNK_NAMESPACE}" \
                "${pod}" \
                -- env "TEST_PASSWORD=${password}" \
                sh -c '
                    curl -sk \
                        -o /dev/null \
                        -w "%{http_code}" \
                        -u "admin:${TEST_PASSWORD}" \
                        https://127.0.0.1:8089/services/server/info?output_mode=json
                ' 2>/dev/null || true
        )"

        unset password

        if [[ "${status}" == "200" ]]
        then
            SPLUNK_ADMIN_SECRET_NAME="${candidate}"
            echo "[OK] Authoritative Splunk admin Secret: ${SPLUNK_ADMIN_SECRET_NAME}"
            return 0
        fi
    done < <(
        kubectl get secrets \
            -n "${SPLUNK_NAMESPACE}" \
            -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'
    )

    echo "[ERROR] Could not identify an Operator-managed Secret accepted by Splunk"
    return 1
}

###############################################################################
# Header
###############################################################################

echo
echo "=================================================="
echo " DEPLOY SPLUNK ENTERPRISE"
echo "=================================================="
echo
echo "Architecture : Splunk Operator for Kubernetes"
echo "Operator     : ${SPLUNK_OPERATOR_VERSION}"
echo "Namespace    : ${SPLUNK_NAMESPACE}"
echo "Standalone   : ${SPLUNK_STANDALONE_NAME}"
echo "Web URL      : ${SPLUNK_WEB_URL}"
echo

###############################################################################
# STEP 1 — Validate prerequisites
###############################################################################

echo "[STEP 1] Validate prerequisites"

for command_name in kubectl openssl curl lsof
do
    command -v "${command_name}" >/dev/null 2>&1 || {
        echo "[ERROR] ${command_name} unavailable"
        exit 1
    }
done

kubectl get --raw='/readyz' \
    --request-timeout="${REQUEST_TIMEOUT}" \
    >/dev/null

echo "[OK] Kubernetes API reachable"
echo "[OK] Required tooling available"

###############################################################################
# STEP 2 — Converge Splunk Operator
###############################################################################

echo
echo "[STEP 2] Converge Splunk Operator for Kubernetes"

if kubectl get deployment "${SPLUNK_OPERATOR_DEPLOYMENT}" \
    -n "${SPLUNK_OPERATOR_NAMESPACE}" \
    >/dev/null 2>&1
then
    echo "[OK] Splunk Operator deployment already installed"
else
    echo "[INFO] Installing Splunk Operator ${SPLUNK_OPERATOR_VERSION}"

    kubectl apply \
        --server-side \
        -f "https://github.com/splunk/splunk-operator/releases/download/${SPLUNK_OPERATOR_VERSION}/splunk-operator-cluster.yaml"

    echo "[OK] Splunk Operator manifest applied"
fi

###############################################################################
# STEP 3 — Configure Operator
###############################################################################

echo
echo "[STEP 3] Configure Splunk Operator"

kubectl set env deployment/"${SPLUNK_OPERATOR_DEPLOYMENT}" \
    -n "${SPLUNK_OPERATOR_NAMESPACE}" \
    "SPLUNK_GENERAL_TERMS=${SPLUNK_GENERAL_TERMS}"

echo "[OK] SPLUNK_GENERAL_TERMS configured on Operator"

kubectl rollout status \
    deployment/"${SPLUNK_OPERATOR_DEPLOYMENT}" \
    -n "${SPLUNK_OPERATOR_NAMESPACE}" \
    --timeout="${READY_TIMEOUT}"

echo "[OK] Splunk Operator deployment ready"

kubectl get crd "${SPLUNK_STANDALONE_CRD}" >/dev/null

echo "[OK] Required Standalone CRD available"

###############################################################################
# STEP 4 — Converge Splunk namespace
###############################################################################

echo
echo "[STEP 4] Converge Splunk namespace"

kubectl create namespace "${SPLUNK_NAMESPACE}" \
    --dry-run=client \
    -o yaml |
    kubectl apply -f -

echo "[OK] Namespace available: ${SPLUNK_NAMESPACE}"

###############################################################################
# STEP 5 — Resolve storage
###############################################################################

echo
echo "[STEP 5] Resolve storage"

if [[ -n "${SPLUNK_STORAGE_CLASS:-}" ]]
then
    STORAGE_CLASS="${SPLUNK_STORAGE_CLASS}"

    kubectl get storageclass "${STORAGE_CLASS}" >/dev/null 2>&1 || {
        echo "[ERROR] StorageClass not found: ${STORAGE_CLASS}"
        kubectl get storageclass -o wide
        exit 1
    }

    echo "[OK] Splunk StorageClass (explicit override): ${STORAGE_CLASS}"
else
    STORAGE_CLASS="$(
        kubectl get storageclass \
            -o jsonpath='{.items[?(@.metadata.annotations.storageclass\.kubernetes\.io/is-default-class=="true")].metadata.name}'
    )"

    if [[ -z "${STORAGE_CLASS}" ]]
    then
        echo "[ERROR] No default StorageClass found"
        kubectl get storageclass -o wide
        exit 1
    fi

    echo "[OK] Splunk StorageClass (auto-detected default): ${STORAGE_CLASS}"
fi

###############################################################################
# STEP 5b — Resolve license
###############################################################################

echo
echo "[STEP 5b] Resolve license configuration"

SPLUNK_LICENSE_FILE="${SPLUNK_LICENSE_FILE:-${ROOT_DIR}/shared/secrets/runtime/splunk_enterprise.lic}"

LICENSE_VOLUME_YAML=""
LICENSE_URL_YAML=""

if [[ -f "${SPLUNK_LICENSE_FILE}" ]]
then
    echo "[INFO] Found license file -- using it"

    kubectl create configmap splunk-licenses \
        -n "${SPLUNK_NAMESPACE}" \
        --from-file=enterprise.lic="${SPLUNK_LICENSE_FILE}" \
        --dry-run=client \
        -o yaml |
        kubectl apply -f -

    LICENSE_VOLUME_YAML="
  volumes:
    - name: licenses
      configMap:
        name: splunk-licenses"

    LICENSE_URL_YAML="
  licenseUrl: /mnt/licenses/enterprise.lic"

    echo "[OK] License ConfigMap converged"
else
    echo "[INFO] No license file found"
    echo "[INFO] Using Splunk Operator supported default trial license"
fi

###############################################################################
# STEP 6 — Apply Splunk Standalone
###############################################################################

echo
echo "[STEP 6] Apply Splunk Standalone Custom Resource"

cat <<SPLUNK_CR_EOF | kubectl apply -f -
apiVersion: enterprise.splunk.com/v4
kind: Standalone
metadata:
  name: ${SPLUNK_STANDALONE_NAME}
  namespace: ${SPLUNK_NAMESPACE}
spec:
  replicas: 1

  etcVolumeStorageConfig:
    storageClassName: ${STORAGE_CLASS}
    storageCapacity: ${SPLUNK_ETC_STORAGE}

  varVolumeStorageConfig:
    storageClassName: ${STORAGE_CLASS}
    storageCapacity: ${SPLUNK_VAR_STORAGE}

  resources:
    requests:
      cpu: "0.5"
      memory: 2Gi
    limits:
      cpu: "2"
      memory: 8Gi
${LICENSE_URL_YAML}${LICENSE_VOLUME_YAML}
SPLUNK_CR_EOF

echo "[OK] Standalone Custom Resource applied"

###############################################################################
# STEP 7 — Wait for readiness
###############################################################################

echo
echo "[STEP 7] Wait for Splunk Enterprise readiness"

echo "[INFO] Waiting for Standalone/${SPLUNK_STANDALONE_NAME} to report phase=Ready"
echo "[INFO] Timeout: ${READY_TIMEOUT}"

elapsed=0
timeout_seconds="${READY_TIMEOUT%s}"

while true
do
    PHASE="$(
        kubectl get standalone "${SPLUNK_STANDALONE_NAME}" \
            -n "${SPLUNK_NAMESPACE}" \
            -o jsonpath='{.status.phase}' \
            2>/dev/null || true
    )"

    if [[ "${PHASE}" == "Ready" ]]
    then
        echo "[OK] Standalone/${SPLUNK_STANDALONE_NAME} is Ready"
        break
    fi

    if (( elapsed >= timeout_seconds ))
    then
        echo "[ERROR] Standalone/${SPLUNK_STANDALONE_NAME} did not reach Ready within ${READY_TIMEOUT}"
        kubectl describe standalone \
            "${SPLUNK_STANDALONE_NAME}" \
            -n "${SPLUNK_NAMESPACE}" || true
        kubectl get pods \
            -n "${SPLUNK_NAMESPACE}" \
            -o wide || true
        exit 1
    fi

    echo "[INFO] Standalone/${SPLUNK_STANDALONE_NAME} phase: ${PHASE:-unknown} (${elapsed}/${timeout_seconds}s)"

    sleep 10
    elapsed=$((elapsed + 10))
done

###############################################################################
# STEP 8 — Discover authoritative credentials
###############################################################################

echo
echo "[STEP 8] Resolve Splunk Operator-managed credentials"

discover_splunk_admin_secret

###############################################################################
# STEP 9 — Ensure managed Web access
###############################################################################

echo
echo "[STEP 9] Ensure Splunk Web access"

splunk_web_forward_ensure
# dbplat-workload-feed: every database workload's progress lines -> Splunk
bash "${ROOT_DIR}/observability/splunk/lib/workload_feed.sh" ensure || echo "[WARN] workload feed to Splunk not started"
# dbplat-splunk-dashboards: install the platform dashboards (observability/splunk/dashboards)
bash "${ROOT_DIR}/observability/splunk/lib/install_dashboards.sh" || echo "[WARN] Splunk dashboards not installed"
bash "${ROOT_DIR}/platform/lib/ship_results.sh" || echo "[WARN] test results not sent"   # dbplat-results-ship

###############################################################################
# STEP 10 — Validate
###############################################################################

echo
echo "[STEP 10] Validate Splunk deployment"

bash "${SCRIPT_DIR}/validate.sh"

###############################################################################
# Complete
###############################################################################

echo
echo "=================================================="
echo " SPLUNK ENTERPRISE DEPLOYMENT COMPLETE"
echo "=================================================="
echo
echo "Splunk Web"
echo "  URL      : ${SPLUNK_WEB_URL}"
echo "  Username : admin"
echo "  Password : stored in ${SPLUNK_ADMIN_SECRET_NAME}"
echo
echo "Retrieve the current password with:"
echo "  kubectl get secret ${SPLUNK_ADMIN_SECRET_NAME} \\"
echo "    -n ${SPLUNK_NAMESPACE} \\"
echo "    -o jsonpath='{.data.password}' | base64 -d"
echo
echo "Web access is managed by the Splunk deployment lifecycle."
echo "Destroying Splunk will stop the managed port-forward."
echo
