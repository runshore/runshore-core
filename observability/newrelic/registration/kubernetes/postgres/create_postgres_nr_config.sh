#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE_DIR="$(cd "$SCRIPT_DIR/../../.." && pwd)"
. "$BASE_DIR/common/lib.sh"
load_env
echo "======================================"
echo " STEP 04 - CREATE NR POSTGRES CONFIG"
echo "======================================"
SECRET_NS="newrelic"
SECRET_NAME="newrelic-postgres-secret"
###############################################################################
# LOAD SECRET VALUES
###############################################################################
echo "[STEP 1] Load secret values..."
NR_USER=$(kubectl get secret "$SECRET_NAME" -n "$SECRET_NS" \
  -o jsonpath='{.data.username}' | base64 -d)
NR_PASSWORD=$(kubectl get secret "$SECRET_NAME" -n "$SECRET_NS" \
  -o jsonpath='{.data.password}' | base64 -d)
NR_DATABASE=$(kubectl get secret "$SECRET_NAME" -n "$SECRET_NS" \
  -o jsonpath='{.data.database}' | base64 -d)
NR_HOST=$(kubectl get secret "$SECRET_NAME" -n "$SECRET_NS" \
  -o jsonpath='{.data.host}' | base64 -d)
NR_PORT=$(kubectl get secret "$SECRET_NAME" -n "$SECRET_NS" \
  -o jsonpath='{.data.port}' | base64 -d)
echo "[OK] Secret values loaded"
###############################################################################
# PATCH NR CONFIGMAP
###############################################################################
echo "[STEP 2] Update NR integrations ConfigMap..."
# SSL_MODE is NOT a real field in nri-postgresql's schema — confirmed
# against New Relic's own official k8s sample config
# (github.com/newrelic/nri-postgresql/blob/master/postgresql-config.yml.k8s_sample),
# which uses ENABLE_SSL (boolean) instead. This is why the integration's
# health check reported success while zero PostgresqlSample events ever
# reached New Relic — SSL_MODE was being silently ignored, not applied.
# ENABLE_SSL: false matches what "require" was clearly trying to control,
# appropriate for this local test cluster (CNPG's self-signed internal CA
# would otherwise fail certificate validation). COLLECTION_LIST added per
# the same official sample — required to actually collect per-database
# metrics, not just instance-level heartbeat data.
kubectl patch configmap newrelic-bundle-nrk8s-integrations-cfg \
-n newrelic \
--type merge \
-p "{
  \"data\": {
    \"postgres-config.yml\": \"integrations:\n  - name: nri-postgresql\n    env:\n      HOSTNAME: ${NR_HOST}\n      PORT: ${NR_PORT}\n      USERNAME: ${NR_USER}\n      PASSWORD: ${NR_PASSWORD}\n      DATABASE: ${NR_DATABASE}\n      ENABLE_SSL: false\n      COLLECTION_LIST: '[\\\"${NR_DATABASE}\\\"]'\n    interval: 15s\n\"
  }
}"
echo "[OK] ConfigMap updated"
###############################################################################
# RESTART DAEMONSET
###############################################################################
echo "[STEP 3] Restart NR DaemonSet..."
kubectl rollout restart daemonset newrelic-bundle-nrk8s-kubelet -n newrelic
kubectl rollout status daemonset newrelic-bundle-nrk8s-kubelet -n newrelic
echo "[OK] DaemonSet restarted"
echo "======================================"
echo " NR POSTGRES CONFIG READY"
echo "======================================"
