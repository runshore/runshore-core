#!/usr/bin/env bash

set -euo pipefail

kubectl get nodes -o wide
kubectl get pods -A

kubectl wait \
--for=condition=Ready nodes \
--all \
--timeout=300s

echo "[OK] Cluster validated"
