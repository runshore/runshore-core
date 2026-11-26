#!/usr/bin/env bash
set -euo pipefail

echo "======================================"
echo " REFRESH NEW RELIC AGENTS"
echo "======================================"

NS="newrelic"
DS="newrelic-bundle-nrk8s-kubelet"

echo "[STEP 1] Restart daemonset"

kubectl rollout restart daemonset/${DS} -n ${NS}

echo
echo "[STEP 2] Wait for rollout"

kubectl rollout status daemonset/${DS} -n ${NS}

echo
echo "[STEP 3] Verify fresh pods"

kubectl get pods -n ${NS} | grep nrk8s-kubelet

echo
echo "[STEP 4] Show fresh logs only"

POD=$(kubectl get pods -n ${NS} \
| awk '/nrk8s-kubelet/ {print $1; exit}')

kubectl logs -n ${NS} \
-c agent \
${POD} \
--since=1m \
| grep -Ei 'postgres|health|metric|error|failed' || true

echo
echo "======================================"
echo " AGENT REFRESH COMPLETE"
echo "======================================"

