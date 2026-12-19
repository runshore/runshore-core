#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"
ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../../.." && pwd
)"
cd "${ROOT_DIR}"
source "${ROOT_DIR}/shared/env/platform.env"
LOG_FILE="${LOG_ROOT}/deploy_metrics_server.log"
mkdir -p "${LOG_ROOT}"
exec > >(tee -a "${LOG_FILE}") 2>&1
echo
echo "=================================================="
echo " DEPLOY METRICS SERVER"
echo "=================================================="
if kubectl get deployment metrics-server -n kube-system >/dev/null 2>&1
then
echo
echo "[OK] Metrics Server already deployed"
else
echo
echo "[STEP 1] Deploy Metrics Server"
kubectl apply -f \
https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml

echo
echo "[STEP 1b] Patch Metrics Server for local/minikube kubelet certs"
echo "[INFO] minikube's kubelet serving cert has no IP SANs, so metrics-server"
echo "[INFO] can't verify TLS against it by default — this is what caused the"
echo "[INFO] Metrics Server to sit at 0/1 Ready indefinitely and, downstream,"
echo "[INFO] blocked a namespace from finishing termination during destroy."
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
fi
echo
echo "[STEP 2] Wait For Deployment"
kubectl rollout status deployment/metrics-server -n kube-system --timeout=300s
echo
echo "[STEP 3] Wait For Metrics API Readiness"
METRICS_API_ATTEMPTS=30
for ((i=1;i<=METRICS_API_ATTEMPTS;i++))
do
    echo "[INFO] Metrics API attempt: ${i}/${METRICS_API_ATTEMPTS}"
    if kubectl top nodes >/dev/null 2>&1
    then
        echo "[OK] Metrics API available"
        break
    fi
    if [[ "${i}" -eq "${METRICS_API_ATTEMPTS}" ]]; then
        echo "[ERROR] Metrics API did not become available after $((METRICS_API_ATTEMPTS * 10))s."
        echo "[ERROR] Check: kubectl logs -n kube-system -l k8s-app=metrics-server"
        exit 1
    fi
    sleep 10
done
echo
echo "[STEP 4] Validate"
kubectl get deployment metrics-server -n kube-system
kubectl get pods -n kube-system -l k8s-app=metrics-server
kubectl top nodes
echo
echo "=================================================="
echo " METRICS SERVER READY"
echo "=================================================="
