#!/usr/bin/env bash

set -Eeuo pipefail

BASE_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../" && pwd
)"

source "${BASE_DIR}/shared/env/eks.env"

LOG_DIR="${BASE_DIR}/platform/cloud/aws/eks/runtime/logs"
EVIDENCE_DIR="${BASE_DIR}/platform/cloud/aws/eks/runtime/evidence"

mkdir -p "${LOG_DIR}" "${EVIDENCE_DIR}"

LOG_FILE="${LOG_DIR}/validate_eks_$(date +%Y%m%d_%H%M%S).log"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo
echo "=================================================="
echo " VALIDATE EKS"
echo "=================================================="

echo
echo "[STEP 1] Update Kubeconfig"

aws eks update-kubeconfig \
  --region "${AWS_REGION}" \
  --name "${EKS_CLUSTER_NAME}"

echo
echo "[STEP 2] Validate Cluster"

aws eks describe-cluster \
  --region "${AWS_REGION}" \
  --name "${EKS_CLUSTER_NAME}"

echo
echo "[STEP 3] Validate Node Groups"

aws eks list-nodegroups \
  --region "${AWS_REGION}" \
  --cluster-name "${EKS_CLUSTER_NAME}"

echo
echo "[STEP 4] Validate Kubernetes Nodes"

kubectl get nodes -o wide

echo
echo "[STEP 5] Validate Kubernetes Workloads"

kubectl get pods -A

echo
echo "[STEP 6] Capture Evidence"

kubectl get nodes -o wide \
> "${EVIDENCE_DIR}/$(date +%Y%m%d)_nodes.txt"

kubectl get pods -A \
> "${EVIDENCE_DIR}/$(date +%Y%m%d)_pods.txt"

echo
echo "=================================================="
echo " EKS VALIDATION COMPLETE"
echo "=================================================="
