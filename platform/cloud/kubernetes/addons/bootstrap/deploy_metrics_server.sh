#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"

cd "$ROOT_DIR"

echo
echo "=================================================="
echo " INSTALL METRICS SERVER"
echo "=================================================="
echo

echo "[INFO] Validate Kubernetes API access"
echo

kubectl get nodes >/dev/null

echo
echo "[OK] Kubernetes API reachable"
echo

echo
echo "[INFO] Deploy metrics-server"
echo

kubectl apply -f \
https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml

echo
echo "[INFO] Patch metrics-server for kubeadm/containerd environments"
echo

kubectl patch deployment metrics-server \
-n kube-system \
--type='json' \
-p='[
  {
    "op":"add",
    "path":"/spec/template/spec/containers/0/args/-",
    "value":"--kubelet-insecure-tls"
  },
  {
    "op":"add",
    "path":"/spec/template/spec/containers/0/args/-",
    "value":"--kubelet-preferred-address-types=InternalIP,Hostname,ExternalIP"
  }
]'

echo
echo "[INFO] Wait for metrics-server rollout"
echo

kubectl rollout status deployment/metrics-server \
-n kube-system \
--timeout=300s

echo
echo "[INFO] Wait for Metrics API readiness"
echo

ATTEMPTS=30

for ((i=1;i<=ATTEMPTS;i++))
do

    echo "[INFO] Metrics API attempt: $i"

    if kubectl top nodes >/dev/null 2>&1
    then

        echo
        echo "[OK] Metrics API available"
        echo

        break

    fi

    sleep 10

done

echo
echo "[INFO] Cluster node metrics"
echo

kubectl top nodes

echo
echo "[INFO] Cluster pod metrics"
echo

kubectl top pods -A

echo
echo "[OK] Metrics-server deployment complete"
echo
