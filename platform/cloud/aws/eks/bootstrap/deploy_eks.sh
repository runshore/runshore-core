#!/usr/bin/env bash
set -Eeuo pipefail
BASE_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../" && pwd
)"
source "${BASE_DIR}/shared/env/eks.env"
# enough vCPU quota for 3 x 4 vCPU nodes? (read-only; stops before anything is built)
bash "${BASE_DIR}/platform/lib/cloud_capacity_check.sh" aws || exit 1
TF_DIR="${BASE_DIR}/${EKS_TERRAFORM_DIR}"
LOG_DIR="${BASE_DIR}/platform/cloud/aws/eks/runtime/logs"
mkdir -p "${LOG_DIR}"
LOG_FILE="${LOG_DIR}/deploy_eks_$(date +%Y%m%d_%H%M%S).log"
exec > >(tee -a "${LOG_FILE}") 2>&1
echo
echo "=================================================="
echo " EKS DEPLOYMENT"
echo "=================================================="
echo
echo "[INFO] Cluster"
echo "${EKS_CLUSTER_NAME}"
echo
echo "[INFO] Region"
echo "${AWS_REGION}"
echo
echo "[INFO] Terraform Directory"
echo "${TF_DIR}"
cd "${TF_DIR}"
echo
echo "[STEP 1] Terraform Init"
terraform init
echo
echo "[STEP 2] Terraform Validate"
terraform validate
echo
echo "[STEP 3] Terraform Plan"
terraform plan -out eks.plan
echo
echo "[STEP 4] Terraform Apply"
terraform apply -auto-approve eks.plan
echo
echo "[STEP 5] Configure kubectl"
echo
echo "[INFO] EKS is AWS-managed — no SSH/SCP kubeconfig fetch needed,"
echo "[INFO] unlike the kubeadm-on-EC2 path. One AWS API call is enough."
aws eks update-kubeconfig \
    --name "${EKS_CLUSTER_NAME}" \
    --region "${AWS_REGION}"
echo
echo "[STEP 6] Verify Kubernetes API reachable"
if ! kubectl get --raw='/readyz' --request-timeout=30s >/dev/null 2>&1
then
    echo "[ERROR] Kubernetes API not reachable after update-kubeconfig"
    echo "[ERROR] Terraform apply succeeded, but kubectl still cannot reach the cluster."
    echo "[ERROR] Check: aws eks describe-cluster --name ${EKS_CLUSTER_NAME} --region ${AWS_REGION}"
    exit 1
fi
echo "[OK] Kubernetes API reachable"
echo
echo "=================================================="
echo " EKS DEPLOYMENT COMPLETE"
echo "=================================================="
