#!/usr/bin/env bash
# Helm 4: retry a field-ownership conflict on redeploy (platform/lib/helm_compat.sh)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../platform/lib/helm_compat.sh"

set -euo pipefail

BASE_DIR="${HOME}/platform-orchestration-next/gitops/argocd"
LOG_DIR="${BASE_DIR}/logs"
RUNTIME_DIR="${BASE_DIR}/runtime"

LOG_FILE="${LOG_DIR}/deploy_argocd.log"
VALUES_FILE="${RUNTIME_DIR}/argocd-values.yaml"
PASSWORD_FILE="${RUNTIME_DIR}/admin-password.txt"

mkdir -p "${LOG_DIR}"
mkdir -p "${RUNTIME_DIR}"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo "=================================================="
echo "ARGOCD DEPLOYMENT"
echo "=================================================="
echo "Timestamp : $(date)"
echo

echo "[STEP 1] Validate kubectl"

command -v kubectl >/dev/null 2>&1

echo "[OK] kubectl installed"

echo
echo "[STEP 2] Validate helm"

command -v helm >/dev/null 2>&1

echo "[OK] helm installed"

echo
echo "[STEP 3] Validate Kubernetes cluster access"

kubectl get nodes

echo "[OK] Cluster reachable"

echo
echo "[STEP 4] Create namespace"

kubectl create namespace argocd \
  --dry-run=client \
  -o yaml | kubectl apply -f -

echo "[OK] Namespace present"

echo
echo "[STEP 5] Configure ArgoCD Helm repository"

helm repo add argo \
  https://argoproj.github.io/argo-helm \
  >/dev/null 2>&1 || true

helm repo update

echo "[OK] Helm repository updated"

echo
echo "[STEP 6] Generate ArgoCD values file"

cat > "${VALUES_FILE}" <<'EOF'
server:
  replicas: 1

  service:
    type: LoadBalancer

  extraArgs:
    - --insecure

controller:
  replicas: 1

repoServer:
  replicas: 1

applicationSet:
  replicaCount: 1

redis:
  enabled: true

dex:
  enabled: false

notifications:
  enabled: false
EOF

echo "[OK] Values file written"

echo
echo "[STEP 7] Deploy ArgoCD"

helm upgrade \
  --install \
  argocd \
  argo/argo-cd \
  --namespace argocd \
  --create-namespace \
  -f "${VALUES_FILE}"

echo "[OK] Helm deployment complete"

echo
echo "[STEP 8] Wait for deployments"

kubectl rollout status \
  deployment/argocd-server \
  -n argocd \
  --timeout=600s

kubectl rollout status \
  deployment/argocd-repo-server \
  -n argocd \
  --timeout=600s

kubectl wait \
  --for=condition=Available \
  deployment \
  --all \
  -n argocd \
  --timeout=600s

echo "[OK] All deployments available"

echo
echo "[STEP 9] Validate ArgoCD pods"

kubectl get pods -n argocd -o wide

echo
echo "[STEP 10] Capture admin password"

kubectl get secret \
  argocd-initial-admin-secret \
  -n argocd \
  -o jsonpath="{.data.password}" \
  | base64 --decode \
  | tee "${PASSWORD_FILE}"

echo
echo "[OK] Password saved to:"
echo "${PASSWORD_FILE}"

echo
echo "[STEP 11] Display services"

kubectl get svc -n argocd

echo
echo "[STEP 12] Display ingress resources"

kubectl get ingress -n argocd || true

echo
echo "[STEP 13] Display Helm release"

helm list -n argocd

echo
echo "=================================================="
echo "ARGOCD DEPLOYMENT SUCCESSFUL"
echo "=================================================="

echo
echo "Namespace:"
echo "  argocd"

echo
echo "Admin user:"
echo "  admin"

echo
echo "Password file:"
echo "  ${PASSWORD_FILE}"

echo
echo "Validate deployment:"
echo "  kubectl get pods -n argocd"

echo
echo "Retrieve services:"
echo "  kubectl get svc -n argocd"
