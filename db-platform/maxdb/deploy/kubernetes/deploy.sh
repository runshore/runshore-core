#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# SAP MaxDB Kubernetes Deployment (local K3s, demo and learning only)
#
# Properties:
#   - Idempotent: a second run changes nothing (same pod, Secret and data)
#   - Creates the credentials Secret only when it does not exist, never prints it
#   - Uses an image built on this machine from YOUR SAP package (image/build.sh)
#   - Always acts on the local Kubernetes context, never on a cloud cluster
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
cd "${ROOT_DIR}"

MANIFEST="${ROOT_DIR}/db-platform/maxdb/manifests/kubernetes/maxdb.yaml"
BUILDER="${ROOT_DIR}/db-platform/maxdb/image/build.sh"
ARCHIVE="${ROOT_DIR}/software/maxdb/images/runshore-maxdb.tar"
RUNTIME_DIR="${ROOT_DIR}/db-platform/maxdb/runtime"
ROLLOUT_TIMEOUT="${MAXDB_ROLLOUT_TIMEOUT:-900s}"

mkdir -p "${RUNTIME_DIR}/logs"
LOG_FILE="${RUNTIME_DIR}/logs/deploy_kubernetes_$(date '+%Y%m%d_%H%M%S').log"
exec > >(tee -a "${LOG_FILE}") 2>&1

# shellcheck source=db-platform/maxdb/common/maxdb_common.sh
source "${ROOT_DIR}/db-platform/maxdb/common/maxdb_common.sh"

on_error()
{
    local exit_code=$?
    trap - ERR
    echo
    echo "=================================================="
    echo " SAP MAXDB KUBERNETES DEPLOYMENT FAILED"
    echo "=================================================="
    echo "[FAIL] Exit code: ${exit_code}"
    echo "[FAIL] Log      : ${LOG_FILE}"
    kubectl get pods,pvc -n "${NAMESPACE}" 2>/dev/null || true
    echo "[INFO] Recent events:"
    kubectl get events -n "${NAMESPACE}" --sort-by=.lastTimestamp 2>/dev/null | tail -8 || true
    echo "[INFO] Recent MaxDB log:"
    kubectl logs -n "${NAMESPACE}" "deployment/${DEPLOYMENT}" --tail=40 2>/dev/null || true
    exit "${exit_code}"
}
trap on_error ERR

render_manifest()
{
    sed -e "s#__MAXDB_IMAGE__#${IMAGE}#g" -e "s#__MAXDB_DATABASE__#${DATABASE}#g" "${MANIFEST}"
}

# "docker.io/" and "localhost/" prefixes matter to containerd, so match exactly.
image_in_k3s() { grep -qxF "${IMAGE}" <<<"$(sudo -n k3s ctr -n k8s.io images ls -q 2>/dev/null)"; }

# 16 characters: a letter first, then upper-case letters and digits. MaxDB turns
# unquoted names and passwords into upper case, so lower case would be misleading.
new_password()
{
    local tail_part
    tail_part="$(openssl rand -base64 128 | tr -dc 'A-Z0-9' | cut -c1-15)"
    (( ${#tail_part} == 15 )) || { echo "[FAIL] Could not generate a password." >&2; return 1; }
    printf 'R%s' "${tail_part}"
}

echo
echo "=================================================="
echo " SAP MAXDB KUBERNETES DEPLOYMENT"
echo "=================================================="
echo
echo "Context    : ${KUBE_CONTEXT}"
echo "Namespace  : ${NAMESPACE}"
echo "Database   : ${DATABASE}"
echo "Image      : ${IMAGE}"
echo

echo "[1/7] Validating prerequisites..."
kubectl cluster-info >/dev/null 2>&1 || { echo "[FAIL] Kubernetes API is unavailable (context ${KUBE_CONTEXT})."; exit 1; }
if [[ -f "${ROOT_DIR}/platform/lib/k8s_disk_check.sh" ]]; then
    # shellcheck source=/dev/null
    source "${ROOT_DIR}/platform/lib/k8s_disk_check.sh"
    dbplat_check_node_disk || { echo "[FAIL] Kubernetes node disk almost full -- see above"; exit 1; }
fi
render_manifest | kubectl apply --dry-run=client -n "${NAMESPACE}" -f - >/dev/null
echo "[PASS] Kubernetes and the manifest are ready."

echo
echo "[2/7] Checking the MaxDB image in K3s..."
command -v k3s >/dev/null 2>&1 || { echo "[FAIL] k3s is not on this machine. Run this on the Linux host that runs K3s."; exit 1; }
sudo -n true 2>/dev/null || { echo "[FAIL] sudo needs your password first. Run: sudo -v   then run this again."; exit 1; }
if [[ "${MAXDB_REIMPORT:-}" != "1" ]] && image_in_k3s; then
    echo "[PASS] Image already in K3s."
else
    if [[ ! -f "${ARCHIVE}" ]]; then
        echo "[FAIL] No MaxDB image yet. RunShore does not supply SAP software. Build it first:"
        echo "       1. Save your SAP MaxDB package in ${ROOT_DIR}/software/maxdb/media/"
        echo "       2. Run: bash ${BUILDER#"${ROOT_DIR}"/}"
        echo "       3. Run this deploy again."
        exit 1
    fi
    echo "[INFO] Importing ${ARCHIVE#"${ROOT_DIR}"/} into K3s..."
    sudo -n k3s ctr -n k8s.io images import "${ARCHIVE}"
    image_in_k3s || { echo "[FAIL] ${IMAGE} is still not listed in K3s after the import."; exit 1; }
    echo "[PASS] Image imported."
fi

echo
echo "[3/7] Converging namespace..."
kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1 || kubectl create namespace "${NAMESPACE}"
echo "[PASS] Namespace ready."

echo
echo "[4/7] Converging the credentials Secret..."
if kubectl get secret "${SECRET}" -n "${NAMESPACE}" >/dev/null 2>&1; then
    echo "[PASS] Secret ${SECRET} already exists; kept unchanged."
else
    DBM_PASSWORD="$(new_password)"
    DBA_PASSWORD="$(new_password)"
    b64() { printf '%s' "$1" | base64 | tr -d '\n'; }
    # Built on stdin, so no password is ever a command argument on this machine.
    {
        echo "apiVersion: v1"
        echo "kind: Secret"
        echo "metadata:"
        echo "  name: ${SECRET}"
        echo "  namespace: ${NAMESPACE}"
        echo "type: Opaque"
        echo "data:"
        echo "  dbm-username: $(b64 DBM)"
        echo "  dbm-password: $(b64 "${DBM_PASSWORD}")"
        echo "  username: $(b64 DBADMIN)"
        echo "  password: $(b64 "${DBA_PASSWORD}")"
    } | kubectl apply -f -
    unset DBM_PASSWORD DBA_PASSWORD
    echo "[PASS] Secret ${SECRET} created with generated passwords (not printed)."
fi

echo
echo "[5/7] Deploying MaxDB and its storage..."
echo "[INFO] The first start creates the database and loads SAP's tutorial data; this takes a few minutes."
render_manifest | kubectl apply -n "${NAMESPACE}" -f -
if [[ "${MAXDB_REIMPORT:-}" == "1" ]]; then
    kubectl rollout restart "deployment/${DEPLOYMENT}" -n "${NAMESPACE}"
fi
kubectl rollout status "deployment/${DEPLOYMENT}" -n "${NAMESPACE}" --timeout="${ROLLOUT_TIMEOUT}"

echo
echo "[6/7] Checking the database..."
POD="$(maxdb_pod)"
[[ -n "${POD}" ]] || { echo "[FAIL] No running MaxDB pod."; exit 1; }
STATE="$(maxdb_dbm "${POD}" db_state)"
grep -qw ONLINE <<<"${STATE}" || { echo "[FAIL] ${DATABASE} is not ONLINE:"; echo "${STATE}"; exit 1; }
maxdb_sql "${POD}" "SELECT 1 FROM DUAL" >/dev/null
echo "[PASS] ${DATABASE} is ONLINE and accepts SQL."

echo
echo "[7/7] Publishing deployment state..."
cat > "${RUNTIME_DIR}/deployment.json" <<JSON
{
  "database": "maxdb",
  "provider": "kubernetes",
  "namespace": "${NAMESPACE}",
  "deployment": "${DEPLOYMENT}",
  "service": "${SERVICE}",
  "database_name": "${DATABASE}",
  "port": 7210,
  "image": "${IMAGE}",
  "storage": { "data": "maxdb-data", "backup": "maxdb-backup" },
  "status": "READY"
}
JSON
kubectl get deployment,pods,service,pvc -n "${NAMESPACE}"

echo
echo "=================================================="
echo " SAP MAXDB READY"
echo "=================================================="
echo
echo "In-cluster endpoint:"
echo "  ${SERVICE}.${NAMESPACE}.svc.cluster.local:7210   database ${DATABASE}"
echo
echo "Open a shell in the pod (dbmcli, sqlcli and loadercli are on the PATH):"
echo "  kubectl --context ${KUBE_CONTEXT} exec -it -n ${NAMESPACE} deploy/${DEPLOYMENT} -- bash"
echo
echo "Validate:"
echo "  bash db-platform/maxdb/deploy/kubernetes/validate.sh"
echo
echo "Log:"
echo "  ${LOG_FILE}"
echo
echo "[PASS] SAP MaxDB Kubernetes platform converged."
