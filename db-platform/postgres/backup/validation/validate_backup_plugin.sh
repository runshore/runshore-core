#!/usr/bin/env bash

set -euo pipefail

echo "======================================"
echo " CLOUDNATIVEPG BACKUP PLUGIN VALIDATION"
echo "======================================"

echo
echo "[1/3] Check Backup CRDs"

kubectl api-resources | grep -i backup || true

echo
echo "[2/3] Check Barman CRDs"

kubectl get crd | grep -i barman || true

echo
echo "[3/3] Check Helm Releases"

helm list -A

echo
echo "Validation complete"
