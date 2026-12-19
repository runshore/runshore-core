#!/usr/bin/env bash

set -euo pipefail

echo "======================================"
echo " STORAGECLASS DEPLOYMENT DISABLED"
echo "======================================"

echo
echo "[INFO] StorageClass lifecycle now handled by:"
echo

echo "bash kubernetes/storage/bootstrap/deploy_ebs_csi.sh"
echo

echo "[INFO] No standalone StorageClass deployment required"
echo
