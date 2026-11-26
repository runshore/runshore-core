#!/usr/bin/env bash
set -Eeuo pipefail

################################################################################
#
# publish_connection_info.sh
#
# Purpose:
#   Publish PostgreSQL runtime connection information for downstream consumers.
#
# Consumers:
#   - PMM
#   - New Relic
#   - Splunk
#   - Backend API
#   - Frontend
#
################################################################################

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
echo "=========================================================="
echo " PostgreSQL Runtime Connection Publisher"
echo "=========================================================="

################################################################################
# Validate prerequisites
################################################################################

command -v kubectl >/dev/null

kubectl get --raw='/readyz' >/dev/null

################################################################################
# Runtime directory
################################################################################

RUNTIME_DIR="${ROOT_DIR}/db-platform/postgres/runtime"

mkdir -p "${RUNTIME_DIR}"

################################################################################
# Discover PostgreSQL Service
################################################################################

SERVICE_NAME="$(
kubectl get svc \
    -n "${POSTGRES_NAMESPACE}" \
    -l cnpg.io/cluster="${POSTGRES_CLUSTER_NAME}" \
    -o jsonpath='{.items[?(@.metadata.name.endsWith("-rw"))].metadata.name}' \
    2>/dev/null || true
)"

if [[ -z "${SERVICE_NAME}" ]]; then
    SERVICE_NAME="${POSTGRES_CLUSTER_NAME}-rw"
fi

################################################################################
# Determine Host
################################################################################

HOST="$(
kubectl get svc \
    "${SERVICE_NAME}" \
    -n "${POSTGRES_NAMESPACE}" \
    -o jsonpath='{.metadata.name}'
)"

################################################################################
# Determine Port
################################################################################

PORT="$(
kubectl get svc \
    "${SERVICE_NAME}" \
    -n "${POSTGRES_NAMESPACE}" \
    -o jsonpath='{.spec.ports[0].port}'
)"

################################################################################
# Secret
################################################################################

SECRET_NAME="${POSTGRES_CLUSTER_NAME}-app"

################################################################################
# Database
################################################################################

DATABASE="${POSTGRES_DATABASE:-postgres}"

################################################################################
# Monitoring User
################################################################################

USERNAME="${POSTGRES_MONITOR_USER:-monitor}"

################################################################################
# Timestamp
################################################################################

GENERATED="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

################################################################################
# Publish JSON
################################################################################

OUTPUT_FILE="${RUNTIME_DIR}/connection.json"

cat > "${OUTPUT_FILE}" <<EOF
{
  "platform": "postgres",
  "type": "postgresql",
  "deployment": "kubernetes",
  "namespace": "${POSTGRES_NAMESPACE}",
  "cluster": "${POSTGRES_CLUSTER_NAME}",
  "service": "${SERVICE_NAME}",
  "host": "${HOST}",
  "port": ${PORT},
  "database": "${DATABASE}",
  "username": "${USERNAME}",
  "secret": "${SECRET_NAME}",
  "generated": "${GENERATED}"
}
EOF

################################################################################
# Evidence
################################################################################

echo
echo "Connection metadata written to:"
echo
echo "  ${OUTPUT_FILE}"
echo

cat "${OUTPUT_FILE}"

echo
echo "[PASS] PostgreSQL runtime metadata published."
