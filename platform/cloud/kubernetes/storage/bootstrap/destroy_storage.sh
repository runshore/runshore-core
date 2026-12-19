#!/usr/bin/env bash

set -Eeuo pipefail

echo
echo "=================================================="
echo " DESTROY STORAGE LAYER"
echo "=================================================="
echo

echo "[STEP 1] Validate tooling"

command -v kubectl >/dev/null
command -v helm >/dev/null

echo "[OK] kubectl available"
echo "[OK] helm available"

echo
echo "[STEP 2] Validate Kubernetes API"

if ! kubectl get --raw='/readyz' \
    --request-timeout=10s >/dev/null 2>&1
then
    echo "[INFO] Kubernetes API unavailable"
    echo "[OK] Kubernetes platform already absent"
    exit 0
fi

echo "[OK] Kubernetes API reachable"

echo
echo "[STEP 3] Remove AWS EBS CSI driver"

if helm status aws-ebs-csi-driver \
    -n kube-system >/dev/null 2>&1
then
    helm uninstall aws-ebs-csi-driver \
        -n kube-system \
        --no-hooks \
        --timeout 30s

    echo "[OK] AWS EBS CSI driver removed"
else
    echo "[OK] AWS EBS CSI driver already absent"
fi

echo
echo "[STEP 4] Remove gp3 StorageClass"

kubectl delete storageclass gp3 \
    --ignore-not-found=true \
    --wait=false \
    --request-timeout=10s

echo
echo "=================================================="
echo " STORAGE LAYER DESTROY COMPLETE"
echo "=================================================="
