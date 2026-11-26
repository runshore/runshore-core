#!/usr/bin/env bash

set -euo pipefail

echo
echo "=================================================="
echo " DESTROY STORAGE LAYER"
echo "=================================================="
echo

helm uninstall aws-ebs-csi-driver \
-n kube-system || true

kubectl delete storageclass gp3 \
--ignore-not-found

echo
echo "[OK] Storage layer removed"
echo
