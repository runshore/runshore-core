#!/usr/bin/env bash
set -euo pipefail

echo "[STEP 06] Restart NR agents"

kubectl rollout restart daemonset  newrelic-bundle-nrk8s-kubelet -n newrelic

echo "[OK] Restart triggered"
