#!/usr/bin/env bash
set -euo pipefail

echo " Validate NR Postgres"

kubectl get pods -n newrelic

echo "---- Logs ----"
kubectl logs -n newrelic -l app=newrelic-bundle-nrk8s-kubelet | grep -i postgres || true

echo "[OK] Validation complete"
