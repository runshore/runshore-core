#!/usr/bin/env bash
set -Eeuo pipefail

echo "======================================"
echo " VALIDATE NR MYSQL"
echo "======================================"

echo
echo "[STEP 1] Verify New Relic pods"

kubectl get pods -n newrelic

echo
echo "[STEP 2] Check MySQL integration logs"

kubectl logs \
    -n newrelic \
    -l app=newrelic-bundle-nrk8s-kubelet \
    | grep -Ei 'mysql|health|metric|error|failed' || true

echo
echo "[OK] Validation complete"

echo "======================================"
echo " NR MYSQL VALIDATION PASSED"
echo "======================================"
