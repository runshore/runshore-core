#!/usr/bin/env python3
import os
import shutil
import time

TARGET_FILE = "observability/newrelic/registration/kubernetes/sybase/register_metrics_pipeline.sh"
BACKUP_DIR = "./runtime/state"

def main():
    print(f"🔄 Preparing to patch registration script: {TARGET_FILE}")
    
    if not os.path.exists(TARGET_FILE):
        print(f"❌ Target file does not exist: {TARGET_FILE}")
        return

    with open(TARGET_FILE, "r") as f:
        content = f.read()

    # The clean, correct implementation reflecting exact diagnostic keys
    expected_content = """#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST_PATH="${SCRIPT_DIR}/manifests/sybase-otel-metrics.yaml"
BRIDGE_SECRET="otel-sybase-secrets-bridge"
SYBASE_NS="sybase"
NR_NS="newrelic"

log() { printf '[observability:register] %s\\n' "$*"; }
die() { printf '[observability:register] ERROR: %s\\n' "$*" >&2; exit 1; }

[[ -f "${MANIFEST_PATH}" ]] || die "Target manifest not found at: ${MANIFEST_PATH}"

log "Checking upstream database readiness status..."
kubectl get deployment platform-sybase -n "${SYBASE_NS}" >/dev/null 2>&1 || die "Core Sybase deployment does not exist."

log "Extracting telemetry tokens from namespace: ${NR_NS}"
NR_SECRET_JSON=$(kubectl get secret newrelic-sybase-nridb-env -n "${NR_NS}" -o json 2>/dev/null) || \\
  die "Could not access newrelic-sybase-nridb-env credentials secret."

# Matches the exact diagnostics: NRIA_LICENSE_KEY and NRIDB_ENCRYPTION_PASSWORD
NR_LICENSE=$(echo "${NR_SECRET_JSON}" | python3 -c "import sys, json; print(json.load(sys.stdin).get('data', {}).get('NRIA_LICENSE_KEY', ''))")
MONITOR_PWD=$(echo "${NR_SECRET_JSON}" | python3 -c "import sys, json; print(json.load(sys.stdin).get('data', {}).get('NRIDB_ENCRYPTION_PASSWORD', ''))")

if [[ -z "${NR_LICENSE}" || -z "${MONITOR_PWD}" ]]; then
  die "Telemetry initialization tokens or monitor passwords missing from source credentials keys."
fi

log "Reconciling cross-namespace data bridge secret: ${BRIDGE_SECRET}"
CREATE_BRIDGE=true

CURRENT_BRIDGE=$(kubectl get secret "${BRIDGE_SECRET}" -n "${SYBASE_NS}" -o json 2>/dev/null) || true
if [[ -n "${CURRENT_BRIDGE}" ]]; then
  CURR_LICENSE=$(echo "${CURRENT_BRIDGE}" | python3 -c "import sys, json; print(json.load(sys.stdin).get('data', {}).get('NEW_RELIC_LICENSE_KEY', ''))")
  CURR_PWD=$(echo "${CURRENT_BRIDGE}" | python3 -c "import sys, json; print(json.load(sys.stdin).get('data', {}).get('MONITOR_PASSWORD', ''))")
  
  if [[ "${CURR_LICENSE}" == "${NR_LICENSE}" && "${CURR_PWD}" == "${MONITOR_PWD}" ]]; then
    log "Secret bridge is structurally identical and up to date. Skipping creation."
    CREATE_BRIDGE=false
  fi
fi

if [ "${CREATE_BRIDGE}" = true ]; then
  log "Synchronizing token values into target database namespace..."
  kubectl create secret generic "${BRIDGE_SECRET}" -n "${SYBASE_NS}" \\
    --from-literal=NEW_RELIC_LICENSE_KEY="$(echo "${NR_LICENSE}" | base64 --decode)" \\
    --from-literal=MONITOR_PASSWORD="$(echo "${MONITOR_PWD}" | base64 --decode)" \\
    --dry-run=client -o yaml | kubectl apply -f -
fi

log "Applying multi-cast OTel pipeline layout configurations..."
kubectl apply -f "${MANIFEST_PATH}"

log "Triggering rolling restart transaction loop..."
kubectl rollout restart deployment/otel-sybase-metrics-collector -n "${SYBASE_NS}"
kubectl rollout status deployment/otel-sybase-metrics-collector -n "${SYBASE_NS}" --timeout=60s

log "✅ Dual-destination telemetry metrics channel successfully registered."
"""

    if "NRIDB_ENCRYPTION_PASSWORD" in content and "NRIA_LICENSE_KEY" in content and "Target manifest not found" in content:
        # Check if the block matches completely to maintain idempotency
        if "NRIDB_ENCRYPTION_PASSWORD" in content and "CURR_LICENSE" in content:
            print("✅ Registration script is already configured with environmental diagnostic keys. Skipping.")
            return

    os.makedirs(BACKUP_DIR, exist_ok=True)
    timestamp = time.strftime("%Y%m%d-%H%M%S")
    backup_path = os.path.join(BACKUP_DIR, f"register-script-backup-{timestamp}.sh")
    
    shutil.copyfile(TARGET_FILE, backup_path)
    print(f"💾 Secure backup successfully recorded at path: {backup_path}")

    with open(TARGET_FILE, "w") as f:
        f.write(expected_content)
        
    print("✅ Registration script matched successfully to local environment targets.")

if __name__ == "__main__":
    main()

