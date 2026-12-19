#!/usr/bin/env bash
# Helm 4: retry a field-ownership conflict on redeploy (platform/lib/helm_compat.sh)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../platform/lib/helm_compat.sh"
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
cd "${ROOT_DIR}"
export OBSERVABILITY_ROOT="${ROOT_DIR}/observability"
export LOG_ROOT="${ROOT_DIR}/shared/logs"

PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
PMM_ENV="${ROOT_DIR}/shared/env/pmm.env"

[[ -f "${PLATFORM_ENV}" ]] || { echo "[ERROR] Missing ${PLATFORM_ENV}"; exit 1; }
[[ -f "${PMM_ENV}" ]] || { echo "[ERROR] Missing ${PMM_ENV}"; exit 1; }

source "${PLATFORM_ENV}"
source "${PMM_ENV}"

PMM_NAMESPACE="${PMM_NAMESPACE:-pmm}"
PMM_HELM_RELEASE="${PMM_HELM_RELEASE:-pmm}"
PMM_HELM_REPO="${PMM_HELM_REPO:-https://percona.github.io/percona-helm-charts}"
PMM_CHART="${PMM_CHART:-percona/pmm}"
PMM_STORAGE_SIZE="${PMM_STORAGE_SIZE:-10Gi}"
PMM_READY_TIMEOUT="${PMM_READY_TIMEOUT:-600s}"
# >>> dbplat-pmm-service-type >>>
# A LoadBalancer only gets an address on a cloud (EKS, AKS, GKE). On a local cluster
# (minikube, kind, Docker Desktop, Lima) it stays <pending> forever, so "helm --wait"
# times out although PMM is running. Local clusters use ClusterIP; PMM web is reached
# through web_access.sh (port-forward). PMM_SERVICE_TYPE still overrides.
if [[ -z "${PMM_SERVICE_TYPE:-}" ]]; then
    _dbplat_ctx="$(kubectl config current-context 2>/dev/null || true)"
    case "${SCOPE:-}|${CLOUD_PROVIDER:-}|${_dbplat_ctx}" in
        aws\|*|azure\|*|gcp\|*|*\|aws\|*|*\|azure\|*|*\|gcp\|*|*arn:aws:eks*|*gke_*|*eks*|*aks*)
            PMM_SERVICE_TYPE="LoadBalancer" ;;
        *)
            PMM_SERVICE_TYPE="ClusterIP" ;;
    esac
fi
# <<< dbplat-pmm-service-type <<<
PMM_ADMIN_USER="${PMM_ADMIN_USER:-admin}"
REQUEST_TIMEOUT="${KUBECTL_REQUEST_TIMEOUT:-10s}"

echo
echo "=================================================="
echo " PMM KUBERNETES SERVER DEPLOYMENT"
echo "=================================================="

for command_name in kubectl helm
do
    command -v "${command_name}" >/dev/null 2>&1 || {
        echo "[ERROR] ${command_name} unavailable"
        exit 1
    }
done

kubectl get --raw='/readyz' \
    --request-timeout="${REQUEST_TIMEOUT}" \
    >/dev/null

echo "[STEP 1] Validate prerequisites"
echo "[OK] Kubernetes API reachable"

echo "[STEP 2] Converge namespace"

if ! kubectl get namespace "${PMM_NAMESPACE}" >/dev/null 2>&1
then
    kubectl create namespace "${PMM_NAMESPACE}"
fi

NAMESPACE_PHASE="$(
    kubectl get namespace "${PMM_NAMESPACE}" \
        -o jsonpath='{.status.phase}'
)"

if [[ "${NAMESPACE_PHASE}" != "Active" ]]
then
    echo "[ERROR] Namespace ${PMM_NAMESPACE} is ${NAMESPACE_PHASE}, not Active"
    exit 1
fi

echo "[OK] Namespace ${PMM_NAMESPACE} is Active"

echo "[STEP 3] Converge PMM credentials"

# Percona's PMM 3 Helm documentation requires pmm-secret to exist before
# installing PMM when secret.create=false. The same secret is consumed by
# the Kubernetes PMM Client.
#
# Existing installations created before this lifecycle had no pmm-secret and
# therefore normally use PMM's initial admin/admin credentials. Preserve that
# working credential when a PMM PVC already exists and no secret exists.
#
# New installations should provide PMM_ADMIN_PASSWORD through pmm.env or the
# environment. A generated password is used only for genuinely new installs.

if kubectl get secret pmm-secret -n "${PMM_NAMESPACE}" >/dev/null 2>&1
then
    echo "[OK] pmm-secret already exists"
else
    PMM_STORAGE_EXISTS="false"

    if kubectl get pvc pmm-storage-pmm-0 -n "${PMM_NAMESPACE}" >/dev/null 2>&1
    then
        PMM_STORAGE_EXISTS="true"
    fi

    if [[ -n "${PMM_ADMIN_PASSWORD:-}" ]]
    then
        PMM_PASSWORD="${PMM_ADMIN_PASSWORD}"
        echo "[INFO] Using PMM_ADMIN_PASSWORD supplied by environment"
    elif [[ "${PMM_STORAGE_EXISTS}" == "true" ]]
    then
        PMM_PASSWORD="admin"
        echo "[WARN] Existing PMM storage detected without pmm-secret"
        echo "[WARN] Preserving the PMM initial admin credential for compatibility"
    else
        PMM_PASSWORD="$(python3 - <<'PY'
import secrets
print(secrets.token_urlsafe(32))
PY
)"
        echo "[INFO] Generated initial PMM administrator password"
        echo "[INFO] Password is stored only in Kubernetes Secret pmm-secret"
    fi

    kubectl create secret generic pmm-secret \
        -n "${PMM_NAMESPACE}" \
        --from-literal=PMM_ADMIN_PASSWORD="${PMM_PASSWORD}" \
        --dry-run=client \
        -o yaml |
        kubectl apply -f -

    unset PMM_PASSWORD

    echo "[OK] pmm-secret converged"
fi

kubectl get secret pmm-secret \
    -n "${PMM_NAMESPACE}" \
    -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' |
    base64 --decode >/dev/null

echo "[OK] PMM_ADMIN_PASSWORD present"

echo "[STEP 4] Converge Helm repository"

if ! helm repo list | awk '{print $1}' | grep -qx "percona"
then
    helm repo add percona "${PMM_HELM_REPO}"
fi

helm repo update

echo "[STEP 5] Deploy PMM Server"

# FIX (this session): CONFIRMED ROOT CAUSE, reproduced identically on
# local (minikube) and real GCP GKE deploys: pmm-0's own bundled local
# pmm-agent (used for self-monitoring, agent_id "pmm-server") writes
# /usr/local/percona/pmm/config/pmm-agent.yaml with EMPTY
# server.username/server.password on every container boot, regardless
# of environment -- confirmed the config is wiped back to empty even
# after a direct kubectl exec + sed patch followed by a pod restart,
# ruling out "just needs a restart to pick up a patch" as a fix.
#
# `pmm-admin status` reports "Connected: true" anyway (that check only
# exercises the local heartbeat channel, not the management API), so
# this stayed hidden until something tried an actual authenticated
# management-API call -- e.g. `pmm-admin add mongodb` during PMM
# registration -- which then failed with a generic, misleading
# "Unauthorized. Please check username and password." easy to mistake
# for a target-database credential problem instead of PMM's own agent
# never having valid server credentials.
#
# pmm-client (a separate Deployment, registration/client/kubernetes/
# deploy.sh) never hit this, because it receives
# PMM_AGENT_SERVER_USERNAME/PMM_AGENT_SERVER_PASSWORD as container
# environment variables with PMM_AGENT_SETUP=1, so its entrypoint
# self-configures from those env vars on every boot -- which DOES
# survive restarts, since the values live in the pod spec/Secret, not
# a file we'd have to patch by hand after the fact.
#
# This chart exposes the identical mechanism for pmm-0 itself via the
# `pmmEnv` values key (confirmed: `helm show values percona/pmm`,
# references https://docs.percona.com/percona-monitoring-and-management/
# setting-up/server/docker.html#environment-variables -- the same
# env-var family pmm-client already uses). Setting
# PMM_AGENT_SERVER_USERNAME/PASSWORD here means pmm-0's bundled agent
# self-configures correctly on every boot, the same way pmm-client
# already does -- no more live-patching, no more self-heal-on-restart
# workaround needed in registration scripts.
#
# Re-fetched fresh here (not reusing STEP 3's PMM_PASSWORD variable,
# which is deliberately unset right after the secret is created) --
# this keeps the credential's lifetime in shell state as short as
# possible, same principle STEP 3 already follows.
PMM_AGENT_PASSWORD="$(
    kubectl get secret pmm-secret \
        -n "${PMM_NAMESPACE}" \
        -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' |
    base64 --decode
)"

# >>> dbplat-pmm-service-retype >>>
# Changing an existing Service between LoadBalancer and ClusterIP in place is refused
# (allocated node ports); remove it so Helm recreates it with the right type.
_dbplat_svc_type="$(kubectl get svc monitoring-service -n "${PMM_NAMESPACE}" -o jsonpath='{.spec.type}' 2>/dev/null || true)"
if [[ -n "${_dbplat_svc_type}" && "${_dbplat_svc_type}" != "${PMM_SERVICE_TYPE}" ]]; then
    echo "[INFO] PMM Service type ${_dbplat_svc_type} -> ${PMM_SERVICE_TYPE}: recreating the Service"
    kubectl delete svc monitoring-service -n "${PMM_NAMESPACE}" --wait=true
fi
echo "[INFO] PMM Service type: ${PMM_SERVICE_TYPE}"
# <<< dbplat-pmm-service-retype <<<

helm upgrade --install \
    "${PMM_HELM_RELEASE}" \
    "${PMM_CHART}" \
    --namespace "${PMM_NAMESPACE}" \
    --set secret.create=false \
    --set secret.name=pmm-secret \
    --set service.type="${PMM_SERVICE_TYPE}" \
    --set persistence.size="${PMM_STORAGE_SIZE}" \
    --set pmmEnv.PMM_AGENT_SERVER_USERNAME="${PMM_ADMIN_USER}" \
    --set pmmEnv.PMM_AGENT_SERVER_PASSWORD="${PMM_AGENT_PASSWORD}" \
    --wait \
    --timeout "${PMM_READY_TIMEOUT}"

unset PMM_AGENT_PASSWORD

echo "[STEP 6] Wait for PMM Server"

kubectl rollout status \
    statefulset/pmm \
    -n "${PMM_NAMESPACE}" \
    --timeout="${PMM_READY_TIMEOUT}"

kubectl wait \
    --for=condition=Ready \
    pod/pmm-0 \
    -n "${PMM_NAMESPACE}" \
    --timeout="${PMM_READY_TIMEOUT}"

echo "[OK] PMM Server pod pmm-0 is Ready"



# >>> dbplat-pmm-admin-password >>>
# The server must accept the password in Secret pmm-secret: the PMM client, REGISTER
# and the web login all use it. If the server holds a different one (for example kept
# from an earlier install), set it to the pmm-secret value. Never printed.
echo "[STEP 7c] Converge PMM admin password"
_dbplat_ns="${PMM_NAMESPACE:-pmm}"; _dbplat_user="${PMM_ADMIN_USER:-admin}"
_dbplat_pw_check() {
    kubectl get secret pmm-secret -n "${_dbplat_ns}" -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' | base64 --decode |
        kubectl exec -i -n "${_dbplat_ns}" pmm-0 -- sh -c 'p="$(cat)"; curl -sk -o /dev/null -w "%{http_code}" -u "$1:$p" https://127.0.0.1:8443/v1/server/version' _ "${_dbplat_user}" 2>/dev/null || true
}
_dbplat_code=""; _dbplat_i=0
while [[ ${_dbplat_i} -lt 24 ]]; do
    _dbplat_code="$(_dbplat_pw_check)"
    [[ "${_dbplat_code}" == "200" || "${_dbplat_code}" == "401" ]] && break
    sleep 5; _dbplat_i=$((_dbplat_i + 1))
done
if [[ "${_dbplat_code}" == "200" ]]; then
    echo "[OK] PMM server accepts the pmm-secret password"
elif [[ "${_dbplat_code}" == "401" ]]; then
    echo "[INFO] PMM server holds a different admin password -- setting it to the pmm-secret value"
    kubectl get secret pmm-secret -n "${_dbplat_ns}" -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' | base64 --decode |
        kubectl exec -i -n "${_dbplat_ns}" pmm-0 -- sh -c 'p="$(cat)"; change-admin-password "$p" >/dev/null 2>&1'
    # PMM restarts its login service after a password change: wait for it (up to 3 min).
    _dbplat_i=0
    while [[ ${_dbplat_i} -lt 36 ]]; do
        sleep 5; _dbplat_i=$((_dbplat_i + 1))
        _dbplat_code="$(_dbplat_pw_check)"
        [[ "${_dbplat_code}" == "200" ]] && break
    done
    [[ "${_dbplat_code}" == "200" ]] || { echo "[ERROR] PMM server still rejects the pmm-secret password after 3 min (HTTP ${_dbplat_code:-none})"; kubectl get pod pmm-0 -n "${_dbplat_ns}" 2>&1 | sed 's/^/    /'; exit 1; }
    echo "[OK] PMM admin password converged"
else
    echo "[WARN] Could not check the PMM admin password (HTTP ${_dbplat_code:-none}) -- continuing"
fi
# <<< dbplat-pmm-admin-password <<<
# >>> dbplat-pmm-dashboards >>>
echo "[STEP 7d] Create the Database Assessment Overview dashboard"
SCOPE="${SCOPE:-kubernetes}" bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/dashboards/provision.sh" || echo "[WARN] Dashboard not created"
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/ship_results.sh" || echo "[WARN] test results not sent"   # dbplat-results-ship
# <<< dbplat-pmm-dashboards <<<
echo "[STEP 7] Validate PMM Service"

kubectl get svc monitoring-service \
    -n "${PMM_NAMESPACE}" >/dev/null

echo "[OK] PMM Server Service monitoring-service exists"


echo "[STEP 8] Evidence"

helm list \
    -n "${PMM_NAMESPACE}"

kubectl get statefulset \
    -n "${PMM_NAMESPACE}"

kubectl get pods \
    -n "${PMM_NAMESPACE}"

kubectl get svc \
    -n "${PMM_NAMESPACE}"

kubectl get pvc \
    -n "${PMM_NAMESPACE}"

echo
echo "=================================================="
echo " PMM SERVER CONVERGED"
echo "=================================================="
