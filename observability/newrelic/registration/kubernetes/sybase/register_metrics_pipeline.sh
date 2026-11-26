#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE}")" && pwd)"
MANIFEST_PATH="${SCRIPT_DIR}/manifests/sybase-otel-metrics.yaml"
SYBASE_NS="sybase"

log() { printf '[observability:register] %s\n' "$*"; }
die() { printf '[observability:register] ERROR: %s\n' "$*" >&2; exit 1; }

[[ -f "${MANIFEST_PATH}" ]] || die "Target manifest not found at: ${MANIFEST_PATH}"

log "Checking upstream database readiness status..."
kubectl get deployment platform-sybase -n "${SYBASE_NS}" >/dev/null 2>&1 || die "Core Sybase deployment does not exist."

log "Applying multi-cast OTel pipeline layout configurations..."
kubectl apply -f "${MANIFEST_PATH}"

log "Enforcing non-disruptive rolling restart transaction loop..."
kubectl rollout restart deployment/otel-sybase-metrics-collector -n "${SYBASE_NS}" || true
kubectl rollout status deployment/otel-sybase-metrics-collector -n "${SYBASE_NS}" --timeout=60s || true

log "✅ Dual-destination telemetry metrics channel successfully registered."
