#!/usr/bin/env bash
# Helm 4: retry a field-ownership conflict on redeploy (platform/lib/helm_compat.sh)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../platform/lib/helm_compat.sh"

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
export DATABASE_ROOT="${ROOT_DIR}/db-platform"
export LOG_ROOT="${ROOT_DIR}/shared/logs"
export RUNTIME_ROOT="${ROOT_DIR}/runtime"
export DATABASE_ROOT="${ROOT_DIR}/db-platform"
export LOG_ROOT="${ROOT_DIR}/shared/logs"

# Resolve context configurations natively matching your file tree layout boundaries
export BASE_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export PLATFORM_ENV="${ROOT_DIR}/platform/config/local.env"
ENV_FILE="${ROOT_DIR}/shared/env/platform.env"

[ -f "${PLATFORM_ENV}" ] && source "${PLATFORM_ENV}"
[ -f "${ENV_FILE}" ] && source "${ENV_FILE}"
[ -f "${SCRIPT_DIR}/runtime.env" ] && source "${SCRIPT_DIR}/runtime.env"
source "${ROOT_DIR}/shared/lib/docker_network.sh"
if [ -f "${PLATFORM_ENV}" ]; then source "${PLATFORM_ENV}"; fi   # dbplat-optional-local-env
source ${ENV_FILE}
ensure_assessment_network
cd "${ROOT_DIR}"

[[ -f "${ROOT_DIR}/shared/env/platform.env" ]] && \
    source "${ROOT_DIR}/shared/env/platform.env"

[[ -f "${ROOT_DIR}/shared/env/newrelic.env" ]] && \
    source "${ROOT_DIR}/shared/env/newrelic.env"

SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/secrets.env"

if [[ -f "${SECRETS_ENV}" ]]
then
    set -a
    source "${SECRETS_ENV}"
    set +a
fi

NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"
RELEASE="${NEWRELIC_RELEASE:-newrelic-bundle}"
CHART="${NEWRELIC_CHART:-newrelic/nri-bundle}"
SECRET="${NEWRELIC_LICENSE_SECRET:-newrelic-license}"
SECRET_KEY="${NEWRELIC_LICENSE_SECRET_KEY:-license}"
TIMEOUT="${NEWRELIC_DEPLOY_TIMEOUT:-1800s}"

CLUSTER_NAME="${NEWRELIC_CLUSTER_NAME:-}"

echo
echo "=================================================="
echo " DEPLOY NEW RELIC PLATFORM"
echo "=================================================="

echo
echo "[STEP 1] Validate prerequisites"

for command_name in kubectl helm
do
    command -v "${command_name}" >/dev/null 2>&1 || {
        echo "[ERROR] ${command_name} unavailable"
        exit 1
    }
done

kubectl get --raw='/readyz' \
    --request-timeout=10s \
    >/dev/null

echo "[OK] Kubernetes API reachable"
echo "[OK] Required tooling available"

echo
echo "[STEP 2] Resolve cluster identity"

if [[ -z "${CLUSTER_NAME}" ]]
then
    CLUSTER_NAME="$(
        kubectl config current-context 2>/dev/null |
        sed 's|.*/||'
    )"
fi

if [[ -z "${CLUSTER_NAME}" ]]
then
    echo "[ERROR] Unable to determine cluster name"
    exit 1
fi

echo "[OK] Cluster identity: ${CLUSTER_NAME}"

echo
echo "[STEP 3] Converge namespace"

if kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1
then
    PHASE="$(
        kubectl get namespace "${NAMESPACE}" \
            -o jsonpath='{.status.phase}'
    )"

    if [[ "${PHASE}" == "Terminating" ]]
    then
        echo "[ERROR] Namespace ${NAMESPACE} is terminating"
        echo "[ERROR] Refusing Helm deployment into terminating namespace"
        exit 1
    fi
fi

kubectl create namespace "${NAMESPACE}" \
    --dry-run=client \
    -o yaml |
kubectl apply -f -

echo "[OK] Namespace available: ${NAMESPACE}"

echo
echo "[STEP 4] Resolve New Relic license"
# >>> dbplat-nr-key-check >>>
# Same licence lookup as every other New Relic script (ADMIN first), tested with New
# Relic before anything is installed. The agents read the key only when they start, so
# when ADMIN holds a different key from the cluster, update the Secret and restart them.
source "${ROOT_DIR}/observability/newrelic/lib/licence.sh"
dbplat_newrelic_licence || exit 1
NEW_RELIC_LICENSE_KEY="${NRIA_LICENSE_KEY}"
export NEW_RELIC_LICENSE_KEY
_dbplat_old_key="$(kubectl get secret "${SECRET}" -n "${NAMESPACE}" -o jsonpath="{.data.${SECRET_KEY}}" 2>/dev/null | base64 --decode 2>/dev/null || true)"
if [[ -n "${_dbplat_old_key}" && "${_dbplat_old_key}" != "${NRIA_LICENSE_KEY}" ]]; then
    kubectl create secret generic "${SECRET}" -n "${NAMESPACE}" \
        --from-literal="${SECRET_KEY}=${NRIA_LICENSE_KEY}" \
        --dry-run=client -o yaml | kubectl apply -f - >/dev/null
    kubectl rollout restart daemonset,deployment -n "${NAMESPACE}" >/dev/null 2>&1 || true
    echo "[OK] Licence key changed in ADMIN -- cluster Secret updated, New Relic agents restarted"
fi
unset _dbplat_old_key
# <<< dbplat-nr-key-check <<<

LICENSE_KEY="${NEW_RELIC_LICENSE_KEY:-${NRIA_LICENSE_KEY:-}}"

if [[ -z "${LICENSE_KEY}" ]] && \
   kubectl get secret "${SECRET}" \
       -n "${NAMESPACE}" >/dev/null 2>&1
then
    LICENSE_KEY="$(
        kubectl get secret "${SECRET}" \
            -n "${NAMESPACE}" \
            -o "jsonpath={.data.${SECRET_KEY}}" |
        base64 --decode
    )"
fi

if [[ -z "${LICENSE_KEY}" ]] && \
   kubectl get secret newrelic-license-key \
       -n "${NAMESPACE}" >/dev/null 2>&1
then
    echo "[INFO] Legacy New Relic secret discovered"

    LICENSE_KEY="$(
        kubectl get secret newrelic-license-key \
            -n "${NAMESPACE}" \
            -o jsonpath='{.data.license-key}' |
        base64 --decode
    )"
fi

if [[ -z "${LICENSE_KEY}" ]]
then
    if [[ -t 0 ]]
    then
        read -rsp "Enter New Relic license key: " LICENSE_KEY
        echo
    else
        echo "[ERROR] New Relic license key unavailable"
        echo "[INFO] Set NEW_RELIC_LICENSE_KEY or NRIA_LICENSE_KEY"
        exit 1
    fi
fi

[[ -n "${LICENSE_KEY}" ]] || {
    echo "[ERROR] New Relic license key is empty"
    exit 1
}

echo "[OK] New Relic license available"

echo
echo "[STEP 5] Converge license secret"

kubectl create secret generic "${SECRET}" \
    -n "${NAMESPACE}" \
    --from-literal="${SECRET_KEY}=${LICENSE_KEY}" \
    --dry-run=client \
    -o yaml |
kubectl apply -f -

echo "[OK] License secret available"

echo
echo "[STEP 6] Converge New Relic Helm repository"

helm repo add newrelic \
    https://helm-charts.newrelic.com \
    --force-update

helm repo update

helm show chart "${CHART}" >/dev/null

echo "[OK] New Relic Helm chart available"

echo
echo "[STEP 7] Converge New Relic bundle"

# The nri-metadata-injection sub-chart's webhook cert-generation hook Job
# owns the MutatingWebhookConfiguration's caBundle field outside Helm's
# own SSA tracking. On any upgrade against an existing release, Helm's
# own apply conflicts trying to reclaim a field it doesn't own — confirmed
# tonight (UPGRADE FAILED: conflict... clientConfig.caBundle). Deleting it
# before every upgrade lets the hook Job regenerate it cleanly each time,
# rather than requiring a manual kubectl delete to recover.
# Metrics address of the log forwarder: same region as the licence key
# (eu... keys are EU accounts). Without this the chart defaults to the US
# address and an EU key is refused there (403) -- seen live 2026-10-10.
if [[ -z "${NEW_RELIC_METRICS_ENDPOINT:-}" ]]; then
    case "${LICENSE_KEY}" in
        eu*) NEW_RELIC_METRICS_ENDPOINT="metric-api.eu.newrelic.com" ;;
        *)   NEW_RELIC_METRICS_ENDPOINT="metric-api.newrelic.com" ;;
    esac
fi
echo "[INFO] Log forwarder metrics address: ${NEW_RELIC_METRICS_ENDPOINT}"

kubectl delete mutatingwebhookconfiguration "${RELEASE}-nri-metadata-injection" \
    --ignore-not-found=true
helm upgrade --install "${RELEASE}" \
    "${CHART}" \
    --namespace "${NAMESPACE}" \
    --set-string global.cluster="${CLUSTER_NAME}" \
    --set-string global.customSecretName="${SECRET}" \
    --set-string global.customSecretLicenseKey="${SECRET_KEY}" \
    --set kube-state-metrics.enabled=true \
    --set newrelic-infrastructure.enabled=true \
    `# dbplat-nr-privileged-local: as the clouds (a9b965c) -- agent 1.80.x as non-root` \
    `# crash-loops on its data folder: github.com/newrelic/infrastructure-agent/issues/2333` \
    --set newrelic-infrastructure.privileged=true \
    --set nri-metadata-injection.enabled=true \
    --set newrelic-logging.enabled=true \
    --set-string newrelic-logging.endpoint="${NEW_RELIC_LOG_ENDPOINT}" \
    --set-string newrelic-logging.metricsEndpoint="${NEW_RELIC_METRICS_ENDPOINT}" \
    --set newrelic-pixie.enabled=false \
    --set nri-prometheus.enabled=false \
    --wait \
    --timeout="${TIMEOUT}"
echo "[OK] New Relic Helm release converged"

echo
echo "[STEP 8] Validate New Relic platform"

bash "${ROOT_DIR}/observability/newrelic/deploy/kubernetes/validate.sh"

echo
echo "[STEP 9] Dashboards (one per database; needs the New Relic User API key in ADMIN)"
# dbplat-nr-dashboards
bash "${ROOT_DIR}/observability/newrelic/dashboards/install_dashboards.sh" || echo "[WARN] New Relic dashboards not installed"
bash "${ROOT_DIR}/platform/lib/ship_results.sh" || echo "[WARN] test results not sent"   # dbplat-results-ship

echo
echo "=================================================="
echo " NEW RELIC PLATFORM DEPLOYMENT COMPLETE"
echo "=================================================="
