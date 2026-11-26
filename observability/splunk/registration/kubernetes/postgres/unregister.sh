#!/usr/bin/env bash

set -euo pipefail

export SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"
export OBSERVABILITY_ROOT="${ROOT_DIR}/observability"
LOG_ROOT="${ROOT_DIR}/shared/logs"

cd "${ROOT_DIR}"
export OBSERVABILITY_ROOT
export LOG_ROOT

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/splunk.env"

INTEGRATION_ROOT="${OBSERVABILITY_ROOT}/splunk/postgres-splunk-integration/deploy"
POSTGRES_NAMESPACE="postgres"

echo
echo "=================================================="
echo " UNREGISTER POSTGRES LOGS FROM SPLUNK"
echo "=================================================="

echo
echo "[STEP 1] Remove Fluent Bit DaemonSet"

kubectl delete -f "${INTEGRATION_ROOT}/fluent-bit-daemonset.yaml" --ignore-not-found || echo "[INFO] already absent"

echo
echo "[STEP 2] Remove Fluent Bit configuration"

kubectl delete -f "${INTEGRATION_ROOT}/fluent-bit-config.yaml" --ignore-not-found || echo "[INFO] already absent"

echo
echo "[STEP 3] Remove RBAC"

kubectl delete -f "${INTEGRATION_ROOT}/fluent-bit-rbac.yaml" --ignore-not-found || echo "[INFO] already absent"

echo
echo "[STEP 4] Remove HEC Secret"

kubectl delete secret postgres-splunk-hec -n "${POSTGRES_NAMESPACE}" --ignore-not-found || echo "[INFO] already absent"

echo
echo "[INFO] The Splunk-side HEC token itself is left in place (shared"
echo "[INFO] infrastructure, same convention as PMM's operator/CRD"
echo "[INFO] preservation on database destroy) — only the in-cluster"
echo "[INFO] collector resources are removed."

echo
# dbplat-registered-needs-db: remove the registration record too (the other
# databases' UNREGISTER already did; this one left it behind)
rm -f "${ROOT_DIR}/runtime/state/splunk-registration/postgres-kubernetes.json" \
      "${ROOT_DIR}/runtime/state/splunk-registration/postgres-kubernetes.json.tmp"
echo "[OK] Registration state cleared"
echo "[OK] Postgres Splunk log forwarding removed"
