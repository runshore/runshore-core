#!/usr/bin/env bash
# ==============================================================================
# Name: unregister_metrics_pipeline.sh
# Purpose: Idempotently strip away the metrics pipeline components without
#          impacting the validated core database engine or log infrastructure.
# ==============================================================================
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST_PATH="${SCRIPT_DIR}/manifests/sybase-otel-metrics.yaml"
BRIDGE_SECRET="otel-sybase-secrets-bridge"
SYBASE_NS="sybase"

log() { printf '[observability:unregister] %s\n' "$*"; }

log "Commencing clean tear-down transaction..."

if [[ -f "${MANIFEST_PATH}" ]]; then
  log "Removing metric collector deployment workloads and ConfigMaps..."
  kubectl delete -f "${MANIFEST_PATH}" --ignore-not-found=true --wait=true
fi

if kubectl get secret "${BRIDGE_SECRET}" -n "${SYBASE_NS}" >/dev/null 2>&1; then
  log "Purging local namespace secret bridge..."
  kubectl delete secret "${BRIDGE_SECRET}" -n "${SYBASE_NS}"
fi

log "✅ Metrics telemetry channel cleanly unregistered."

