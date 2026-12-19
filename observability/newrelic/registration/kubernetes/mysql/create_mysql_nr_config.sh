#!/usr/bin/env bash
# dbplat-mysql-extended: EXTENDED_METRICS / EXTENDED_INNODB_METRICS as in register.sh
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE_DIR="$(cd "$SCRIPT_DIR/../../.." && pwd)"

. "$BASE_DIR/common/lib.sh"
load_env

echo "======================================"
echo " STEP 04 - CREATE NR MYSQL CONFIG"
echo "======================================"

SECRET_NS="newrelic"
SECRET_NAME="newrelic-mysql-secret"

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

kubectl patch configmap newrelic-bundle-nrk8s-integrations-cfg \
    -n newrelic \
    --type merge \
    -p "{
  \"data\": {
    \"mysql-config.yml\": \"integrations:\n  - name: nri-mysql\n    env:\n      HOSTNAME: ${NR_HOST}\n      PORT: ${NR_PORT}\n      USERNAME: ${NR_USER}\n      PASSWORD: ${NR_PASSWORD}\n      DATABASE: ${NR_DATABASE}\n      ENABLE_SSL: false\n      EXTENDED_METRICS: true\n      EXTENDED_INNODB_METRICS: true\n    interval: 15s\n\"
  }
}"

echo "[OK] ConfigMap updated"

###############################################################################
# RESTART DAEMONSET
###############################################################################

echo "[STEP 3] Restart NR DaemonSet..."

kubectl rollout restart daemonset/newrelic-bundle-nrk8s-kubelet -n newrelic

kubectl rollout status daemonset/newrelic-bundle-nrk8s-kubelet -n newrelic

echo "[OK] DaemonSet restarted"

echo "======================================"
echo " NR MYSQL CONFIG READY"
echo "======================================"
