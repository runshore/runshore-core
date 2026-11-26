#!/usr/bin/env bash

set -euo pipefail

echo "=================================================="
echo " KUBERNETES WORKER JOIN"
echo "=================================================="

if [[ -f /etc/kubernetes/kubelet.conf ]]
then

    echo
    echo "[INFO] Worker already joined"
    echo "[INFO] Skipping kubeadm join"
    echo

    exit 0

fi

chmod +x /tmp/kubeadm_join_cmd.sh

bash /tmp/kubeadm_join_cmd.sh

echo
echo "=================================================="
echo " WORKER READY"
echo "=================================================="
