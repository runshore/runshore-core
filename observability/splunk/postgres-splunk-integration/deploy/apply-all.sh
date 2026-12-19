#!/bin/bash
set -euo pipefail

NAMESPACE="postgres"
SPLUNK_HEC_TOKEN="${1:-}"

if [ -z "$SPLUNK_HEC_TOKEN" ]; then
  echo "Usage: $0 <splunk-hec-token>"
  echo "Reuse the same token from mongodb-splunk-hec, or mint a new one in Splunk Web."
  exit 1
fi

echo "[1/4] Creating HEC secret..."
kubectl create secret generic postgres-splunk-hec \
  -n "$NAMESPACE" \
  --from-literal=SPLUNK_HEC_TOKEN="$SPLUNK_HEC_TOKEN" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "[2/4] Applying RBAC..."
kubectl apply -f fluent-bit-rbac.yaml

echo "[3/4] Applying ConfigMap..."
kubectl apply -f fluent-bit-config.yaml

echo "[4/4] Applying DaemonSet..."
kubectl apply -f fluent-bit-daemonset.yaml

echo ""
echo "Waiting for DaemonSet rollout..."
kubectl rollout status daemonset/postgres-fluentbit -n "$NAMESPACE" --timeout=120s

echo ""
echo "Done. Verify with:"
echo "  kubectl get pods -n $NAMESPACE -l app=postgres-fluentbit"
echo "  kubectl logs -n $NAMESPACE -l app=postgres-fluentbit --tail=30"
