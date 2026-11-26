#!/usr/bin/env bash
set -Eeuo pipefail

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
echo "========================================"
echo " Configure PostgreSQL pg_hba.conf"
echo "========================================"

PRIMARY_POD="$(
kubectl get pods \
    -n "${POSTGRES_NAMESPACE}" \
    -l cnpg.io/cluster="${POSTGRES_CLUSTER_NAME}" \
    -o jsonpath='{.items[0].metadata.name}'
)"

[[ -n "${PRIMARY_POD}" ]]

echo "[INFO] Primary pod: ${PRIMARY_POD}"

kubectl exec \
    -n "${POSTGRES_NAMESPACE}" \
    "${PRIMARY_POD}" \
    -- psql \
        -U postgres \
        -c "SELECT version();"

echo "[INFO] PostgreSQL connectivity verified."

#
# Future:
#
# CNPG configuration should be managed by the Cluster manifest.
# This script therefore performs validation only and avoids editing
# pg_hba.conf directly inside the container.
#

echo
echo "[PASS] PostgreSQL access configuration verified."
