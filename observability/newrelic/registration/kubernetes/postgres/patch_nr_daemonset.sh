#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

echo "======================================"
echo " STEP 05 - PATCH NEW RELIC CONFIGMAP"
echo "======================================"

NS="newrelic"
CM="newrelic-bundle-nrk8s-integrations-cfg"

echo "[STEP 1] Verify ConfigMap exists..."

kubectl get configmap "$CM" -n "$NS" >/dev/null

echo "[OK] ConfigMap found"

echo "[STEP 2] Create postgres integration config..."

cat >/tmp/postgres-config.yml <<EOF
integrations:
  - name: nri-postgresql
    env:
      HOSTNAME: my-db-pg-primary.postgres.svc.cluster.local
      PORT: 5432
      USERNAME: newrelic
      PASSWORD: nr_password
      DATABASE: postgres
      SSL_MODE: require
    interval: 15s
EOF

echo "[STEP 3] Inject postgres-config.yml into ConfigMap..."

kubectl create configmap "$CM" \
  -n "$NS" \
  --from-file=postgres-config.yml=/tmp/postgres-config.yml \
  --dry-run=client -o yaml \
  | kubectl patch configmap "$CM" \
      -n "$NS" \
      --patch-file /dev/stdin

echo "[STEP 4] Restart DaemonSet..."

kubectl rollout restart daemonset/newrelic-bundle-nrk8s-kubelet -n "$NS"

echo "[STEP 5] Wait for rollout..."

kubectl rollout status daemonset/newrelic-bundle-nrk8s-kubelet -n "$NS"

echo "[OK] New Relic DaemonSet updated"

echo "======================================"
echo " PATCH COMPLETE"
echo "======================================"
