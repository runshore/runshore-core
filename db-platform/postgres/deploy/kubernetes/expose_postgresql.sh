#!/usr/bin/env bash
set -Eeuo pipefail

###############################################################################
#
# expose_postgresql.sh
#
# Purpose:
#   Verify CloudNativePG services and publish endpoint information.
#
###############################################################################

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"

echo
echo "=================================================="
echo " PostgreSQL Service Discovery"
echo "=================================================="

###############################################################################
# Validation
###############################################################################

command -v kubectl >/dev/null

kubectl get --raw='/readyz' >/dev/null

###############################################################################
# Required Services
###############################################################################

RW_SERVICE="${POSTGRES_CLUSTER_NAME}-rw"
RO_SERVICE="${POSTGRES_CLUSTER_NAME}-ro"
R_SERVICE="${POSTGRES_CLUSTER_NAME}-r"

echo
echo "[INFO] Verifying CloudNativePG services..."

for svc in \
    "${RW_SERVICE}" \
    "${RO_SERVICE}" \
    "${R_SERVICE}"
do

    kubectl get svc \
        "${svc}" \
        -n "${POSTGRES_NAMESPACE}" >/dev/null

done

###############################################################################
# Runtime
###############################################################################

mkdir -p "${POSTGRES_RUNTIME_DIR}"

OUTPUT="${POSTGRES_RUNTIME_DIR}/services.json"

RW_PORT="$(
kubectl get svc "${RW_SERVICE}" \
-n "${POSTGRES_NAMESPACE}" \
-o jsonpath='{.spec.ports[0].port}'
)"

RO_PORT="$(
kubectl get svc "${RO_SERVICE}" \
-n "${POSTGRES_NAMESPACE}" \
-o jsonpath='{.spec.ports[0].port}'
)"

cat > "${OUTPUT}" <<EOF
{
  "platform":"postgres",
  "namespace":"${POSTGRES_NAMESPACE}",
  "services":[
    {
      "name":"${RW_SERVICE}",
      "role":"read-write",
      "port":${RW_PORT}
    },
    {
      "name":"${RO_SERVICE}",
      "role":"read-only",
      "port":${RO_PORT}
    },
    {
      "name":"${R_SERVICE}",
      "role":"replica"
    }
  ]
}
EOF

###############################################################################
# Evidence
###############################################################################

echo
kubectl get svc \
    -n "${POSTGRES_NAMESPACE}"

echo
echo "Runtime metadata"

cat "${OUTPUT}"

echo
echo "[PASS] PostgreSQL services verified."
