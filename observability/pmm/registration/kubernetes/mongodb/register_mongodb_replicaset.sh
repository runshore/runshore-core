#!/usr/bin/env bash
# dbplat-count-no-crd: a missing operator (no CRD) counts as 0 instead of a silent exit under pipefail

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/pmm.env"

echo
echo "=================================================="
echo " REGISTER MONGODB REPLICA SET INTO PMM"
echo "=================================================="

require_command() {
    command -v "$1" >/dev/null 2>&1 || {
        echo "[ERROR] Required command not found: $1"
        exit 1
    }
}

require_command kubectl
require_command base64
require_command python3
require_command mktemp

PMM_NAMESPACE="${PMM_NAMESPACE:-pmm}"
PMM_SERVICE="${PMM_SERVICE:-monitoring-service}"
PMM_ADMIN_USER="${PMM_ADMIN_USER:-admin}"

echo
echo "[STEP 1] Discover MongoDB"

PSMDB_COUNT="$(
    { kubectl get psmdb -A --no-headers 2>/dev/null || true; } |
        wc -l |
        tr -d ' '
)"

if [[ "${PSMDB_COUNT}" != "1" ]]; then
    echo "[ERROR] Expected exactly one PSMDB cluster; found ${PSMDB_COUNT}"
    kubectl get psmdb -A
    exit 1
fi

MONGODB_NAMESPACE="$(
    kubectl get psmdb -A \
        -o jsonpath='{.items[0].metadata.namespace}'
)"

MONGODB_RELEASE_NAME="$(
    kubectl get psmdb -A \
        -o jsonpath='{.items[0].metadata.name}'
)"

MONGODB_REPLICA_SET="$(
    kubectl get psmdb \
        -n "${MONGODB_NAMESPACE}" \
        "${MONGODB_RELEASE_NAME}" \
        -o jsonpath='{.spec.replsets[0].name}'
)"

if [[ -z "${MONGODB_REPLICA_SET}" ]]; then
    echo "[ERROR] Unable to determine MongoDB replica set"
    exit 1
fi

echo "[OK] MongoDB namespace : ${MONGODB_NAMESPACE}"
echo "[OK] MongoDB cluster   : ${MONGODB_RELEASE_NAME}"
echo "[OK] Replica set       : ${MONGODB_REPLICA_SET}"

echo
echo "[STEP 2] Validate MongoDB"

MONGODB_RUNNING="$(
    kubectl get pods \
        -n "${MONGODB_NAMESPACE}" \
        -o json |
        python3 -c '
import json
import sys

data = json.load(sys.stdin)

count = 0

for item in data.get("items", []):
    name = item["metadata"]["name"]
    phase = item["status"].get("phase")

    if name.startswith("mongodb-psmdb-db-rs0-") and phase == "Running":
        count += 1

print(count)
'
)"

if [[ "${MONGODB_RUNNING}" -lt 1 ]]; then
    echo "[ERROR] No running MongoDB replica-set members found"
    kubectl get pods -n "${MONGODB_NAMESPACE}"
    exit 1
fi

echo "[OK] Running MongoDB members: ${MONGODB_RUNNING}"

echo
echo "[STEP 3] Discover MongoDB replica-set service"

MONGODB_SERVICE="${MONGODB_RELEASE_NAME}-${MONGODB_REPLICA_SET}"

if ! kubectl get svc \
    -n "${MONGODB_NAMESPACE}" \
    "${MONGODB_SERVICE}" >/dev/null 2>&1; then

    echo "[ERROR] MongoDB service not found: ${MONGODB_SERVICE}"
    kubectl get svc -n "${MONGODB_NAMESPACE}"
    exit 1
fi

MONGODB_CLUSTER_IP="$(
    kubectl get svc \
        -n "${MONGODB_NAMESPACE}" \
        "${MONGODB_SERVICE}" \
        -o jsonpath='{.spec.clusterIP}'
)"

MONGODB_PORT="$(
    kubectl get svc \
        -n "${MONGODB_NAMESPACE}" \
        "${MONGODB_SERVICE}" \
        -o jsonpath='{.spec.ports[0].port}'
)"

MONGODB_PORT="${MONGODB_PORT:-27017}"

if [[ "${MONGODB_CLUSTER_IP}" != "None" ]]; then
    echo "[ERROR] Expected ${MONGODB_SERVICE} to be a headless service"
    echo "[ERROR] clusterIP=${MONGODB_CLUSTER_IP}"
    exit 1
fi

MONGODB_HOST="${MONGODB_SERVICE}.${MONGODB_NAMESPACE}.svc.cluster.local"

echo "[OK] MongoDB service : ${MONGODB_SERVICE}"
echo "[OK] MongoDB host    : ${MONGODB_HOST}"
echo "[OK] MongoDB port    : ${MONGODB_PORT}"

echo
echo "[STEP 4] Discover PMM client"

PMM_CLIENT_POD="$(
    kubectl get pods \
        -n "${PMM_NAMESPACE}" \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' |
        grep '^pmm-client-' |
        head -n 1 || true
)"

if [[ -z "${PMM_CLIENT_POD}" ]]; then
    echo "[ERROR] PMM client pod not found"
    kubectl get pods -n "${PMM_NAMESPACE}"
    exit 1
fi

PMM_CLIENT_PHASE="$(
    kubectl get pod \
        -n "${PMM_NAMESPACE}" \
        "${PMM_CLIENT_POD}" \
        -o jsonpath='{.status.phase}'
)"

if [[ "${PMM_CLIENT_PHASE}" != "Running" ]]; then
    echo "[ERROR] PMM client is not Running: ${PMM_CLIENT_POD}"
    exit 1
fi

echo "[OK] PMM client: ${PMM_CLIENT_POD}"

echo
echo "[STEP 5] Validate PMM client"

kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_CLIENT_POD}" -- \
    pmm-admin status

echo "[OK] PMM client operational"

echo
echo "[STEP 6] Retrieve PMM credentials"

PMM_ADMIN_PASSWORD="$(
    kubectl get secret \
        -n "${PMM_NAMESPACE}" \
        pmm-secret \
        -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' |
        base64 --decode
)"

if [[ -z "${PMM_ADMIN_PASSWORD}" ]]; then
    echo "[ERROR] PMM_ADMIN_PASSWORD is empty"
    exit 1
fi

PMM_ADMIN_PASSWORD_ENCODED="$(
    python3 - "${PMM_ADMIN_PASSWORD}" <<'PY'
import sys
from urllib.parse import quote

print(quote(sys.argv[1], safe=""))
PY
)"

echo "[OK] PMM administrator credentials retrieved"

echo
echo "[STEP 7] Configure PMM client"

PMM_SERVER_URL="https://${PMM_ADMIN_USER}:${PMM_ADMIN_PASSWORD_ENCODED}@${PMM_SERVICE}.${PMM_NAMESPACE}.svc.cluster.local:443"

kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_CLIENT_POD}" -- \
    pmm-admin config \
    "--server-url=${PMM_SERVER_URL}" \
    --server-insecure-tls

echo "[OK] PMM client configured"

echo
echo "[STEP 8] Retrieve MongoDB clusterMonitor credentials"

MONGODB_SECRET_NAME="internal-${MONGODB_RELEASE_NAME}-users"

MONGODB_USER="$(
    kubectl get secret \
        -n "${MONGODB_NAMESPACE}" \
        "${MONGODB_SECRET_NAME}" \
        -o jsonpath='{.data.MONGODB_CLUSTER_MONITOR_USER_ESCAPED}' |
        base64 --decode
)"

MONGODB_PASSWORD="$(
    kubectl get secret \
        -n "${MONGODB_NAMESPACE}" \
        "${MONGODB_SECRET_NAME}" \
        -o jsonpath='{.data.MONGODB_CLUSTER_MONITOR_PASSWORD_ESCAPED}' |
        base64 --decode
)"

if [[ -z "${MONGODB_USER}" ]]; then
    echo "[ERROR] MongoDB clusterMonitor username is empty"
    exit 1
fi

if [[ -z "${MONGODB_PASSWORD}" ]]; then
    echo "[ERROR] MongoDB clusterMonitor password is empty"
    exit 1
fi

echo "[OK] MongoDB clusterMonitor credentials retrieved"

echo
echo "[STEP 9] Prepare MongoDB TLS client certificate for PMM"
# FIX: PSMDB's operator enables mutual TLS by default -- the server closes
# any connection (EOF during handshake) that doesn't present a client
# certificate signed by its own CA. --tls-skip-verify alone only skips the
# *client's* verification of the *server's* cert; it does nothing to
# satisfy the server's requirement that the client present one. Root-caused
# by direct comparison: mongosh against this exact host:port failed with
# "connection closed" with no client cert, and succeeded immediately once
# a client cert was presented -- confirmed independent of pmm-admin, so
# this is a server-side requirement, not a tool-specific quirk.
#
# mongodb-psmdb-db-ssl and mongodb-psmdb-db-ssl-internal were checked and
# found to have identical DNS SANs in this deployment (Percona's default
# behavior without custom certs configured) -- ssl (not ssl-internal) is
# used here as the conventionally client-facing certificate.

MONGODB_TLS_SECRET="${MONGODB_RELEASE_NAME}-ssl"

if ! kubectl get secret \
    -n "${MONGODB_NAMESPACE}" \
    "${MONGODB_TLS_SECRET}" >/dev/null 2>&1; then

    echo "[ERROR] MongoDB TLS secret not found: ${MONGODB_TLS_SECRET}"
    kubectl get secrets -n "${MONGODB_NAMESPACE}"
    exit 1
fi

TLS_WORKDIR="$(mktemp -d)"
trap 'rm -rf "${TLS_WORKDIR}"' EXIT

TLS_CLIENT_PEM="${TLS_WORKDIR}/mongodb-client.pem"
TLS_CA_PEM="${TLS_WORKDIR}/mongodb-ca.pem"

kubectl get secret \
    -n "${MONGODB_NAMESPACE}" \
    "${MONGODB_TLS_SECRET}" \
    -o jsonpath='{.data.tls\.crt}' |
    base64 --decode > "${TLS_CLIENT_PEM}"

kubectl get secret \
    -n "${MONGODB_NAMESPACE}" \
    "${MONGODB_TLS_SECRET}" \
    -o jsonpath='{.data.tls\.key}' |
    base64 --decode >> "${TLS_CLIENT_PEM}"

kubectl get secret \
    -n "${MONGODB_NAMESPACE}" \
    "${MONGODB_TLS_SECRET}" \
    -o jsonpath='{.data.ca\.crt}' |
    base64 --decode > "${TLS_CA_PEM}"

chmod 600 "${TLS_CLIENT_PEM}" "${TLS_CA_PEM}"

if [[ ! -s "${TLS_CLIENT_PEM}" ]]; then
    echo "[ERROR] Extracted MongoDB client certificate/key is empty"
    exit 1
fi

if [[ ! -s "${TLS_CA_PEM}" ]]; then
    echo "[ERROR] Extracted MongoDB CA certificate is empty"
    exit 1
fi

PMM_TLS_CLIENT_PATH="/tmp/pmm-mongodb-client.pem"
PMM_TLS_CA_PATH="/tmp/pmm-mongodb-ca.pem"

kubectl cp \
    "${TLS_CLIENT_PEM}" \
    "${PMM_NAMESPACE}/${PMM_CLIENT_POD}:${PMM_TLS_CLIENT_PATH}"

kubectl cp \
    "${TLS_CA_PEM}" \
    "${PMM_NAMESPACE}/${PMM_CLIENT_POD}:${PMM_TLS_CA_PATH}"

echo "[OK] MongoDB TLS client certificate staged in PMM client pod"

echo
echo "[STEP 10] Remove existing MongoDB PMM registration"

kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_CLIENT_POD}" -- \
    pmm-admin remove mongodb "${MONGODB_RELEASE_NAME}" \
    >/dev/null 2>&1 || true

echo "[OK] Existing registration removed or was absent"

echo
echo "[STEP 11] Register MongoDB with PMM"

kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_CLIENT_POD}" -- \
    pmm-admin add mongodb \
    "${MONGODB_RELEASE_NAME}" \
    "${MONGODB_HOST}:${MONGODB_PORT}" \
    --username="${MONGODB_USER}" \
    --password="${MONGODB_PASSWORD}" \
    --authentication-database=admin \
    --cluster="${MONGODB_REPLICA_SET}" \
    --tls \
    "--tls-certificate-key-file=${PMM_TLS_CLIENT_PATH}" \
    "--tls-ca-file=${PMM_TLS_CA_PATH}"

echo "[OK] MongoDB registration completed"

echo
echo "[STEP 12] Clean up staged TLS material"
# Per repo security requirements: credentials/certificates should not
# linger in a container's filesystem longer than needed for the operation
# that required them.

kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_CLIENT_POD}" -- \
    rm -f "${PMM_TLS_CLIENT_PATH}" "${PMM_TLS_CA_PATH}" \
    || echo "[WARN] Failed to clean up staged TLS files in PMM client pod"

echo "[OK] Cleanup complete"

echo
echo "[STEP 13] Validate PMM inventory"

sleep 10

PMM_LIST="$(
    kubectl exec \
        -n "${PMM_NAMESPACE}" \
        "${PMM_CLIENT_POD}" -- \
        pmm-admin list
)"

printf '%s\n' "${PMM_LIST}"

if ! printf '%s\n' "${PMM_LIST}" |
    grep -w "${MONGODB_RELEASE_NAME}" >/dev/null 2>&1; then

    echo "[ERROR] MongoDB service not found in PMM inventory"
    exit 1
fi

echo "[OK] MongoDB service present in PMM inventory"

echo
echo "[STEP 14] Validate PMM client"

kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${PMM_CLIENT_POD}" -- \
    pmm-admin status

echo
echo "=================================================="
echo " [OK] MONGODB REPLICA SET REGISTERED INTO PMM"
echo "=================================================="
