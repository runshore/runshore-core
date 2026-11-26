#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"

RUNTIME_DIR="${ROOT_DIR}/db-platform/postgres/runtime"
mkdir -p "${RUNTIME_DIR}"

PRIMARY="$(
kubectl get pods \
-n "${POSTGRES_NAMESPACE}" \
-l cnpg.io/cluster="${POSTGRES_CLUSTER_NAME}" \
-o jsonpath='{.items[0].metadata.name}'
)"

STATUS="$(
kubectl get cluster \
"${POSTGRES_CLUSTER_NAME}" \
-n "${POSTGRES_NAMESPACE}" \
-o jsonpath='{.status.phase}'
)"

READY="$(
kubectl get cluster \
"${POSTGRES_CLUSTER_NAME}" \
-n "${POSTGRES_NAMESPACE}" \
-o jsonpath='{.status.readyInstances}'
)"

cat > "${RUNTIME_DIR}/state.json" <<EOF
{
  "platform":"postgres",
  "deployment":"kubernetes",
  "status":"${STATUS}",
  "readyInstances":${READY},
  "primaryPod":"${PRIMARY}",
  "generated":"$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
}
EOF

echo "[PASS] Runtime state published."
