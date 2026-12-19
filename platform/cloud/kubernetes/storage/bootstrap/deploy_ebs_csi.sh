#!/usr/bin/env bash
# Helm 4: retry a field-ownership conflict on redeploy (platform/lib/helm_compat.sh)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../lib/helm_compat.sh"

set -Eeuo pipefail

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"

LOG_FILE="${LOG_ROOT}/ebs_csi_install.log"
STORAGE_RUNTIME_DIR="${RUNTIME_ROOT}/kubernetes/storage/runtime"

mkdir -p "${LOG_ROOT}"
mkdir -p "${STORAGE_RUNTIME_DIR}"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo "======================================"
echo " AWS EBS CSI DEPLOYMENT"
echo "======================================"

AWS_REGION="${AWS_REGION:-eu-west-2}"
EBS_CSI_ROLE_ARN="$(
    cd "${ROOT_DIR}/platform/cloud/aws/eks/terraform/live/dev" &&
    terraform output -raw ebs_csi_role_arn
)"

if [[ -z "${EBS_CSI_ROLE_ARN}" ]]
then
    echo "[ERROR] EBS CSI IAM role ARN could not be resolved"
    exit 1
fi

# Cluster name used to tag every EBS volume the driver creates
# (KubernetesCluster / kubernetes.io/cluster/<name>), so the destroy sweep
# can match leftover volumes to this exact cluster.
EKS_CLUSTER_NAME="${EKS_CLUSTER_NAME:-$(
    cd "${ROOT_DIR}/platform/cloud/aws/eks/terraform/live/dev" &&
    terraform output -raw cluster_name 2>/dev/null || true
)}"

if [[ -z "${EKS_CLUSTER_NAME}" && -f "${ROOT_DIR}/shared/env/eks.env" ]]
then
    source "${ROOT_DIR}/shared/env/eks.env"
fi

if [[ -z "${EKS_CLUSTER_NAME:-}" ]]
then
    echo "[ERROR] EKS cluster name could not be resolved (needed to tag EBS volumes)"
    exit 1
fi

echo "[INFO] EBS volumes will be tagged for cluster: ${EKS_CLUSTER_NAME}"

echo
echo "[INFO] EBS CSI IAM role:"
echo "${EBS_CSI_ROLE_ARN}"

echo
echo "[INFO] Add EBS CSI Helm repo"

helm repo add \
    aws-ebs-csi-driver \
    https://kubernetes-sigs.github.io/aws-ebs-csi-driver

helm repo update

echo
echo "[INFO] Deploy AWS EBS CSI driver"

helm upgrade --install \
    aws-ebs-csi-driver \
    aws-ebs-csi-driver/aws-ebs-csi-driver \
    --namespace kube-system \
    --set controller.serviceAccount.create=true \
    --set controller.serviceAccount.name=ebs-csi-controller-sa \
    --set controller.k8sTagClusterId="${EKS_CLUSTER_NAME}" \
    --set controller.serviceAccount.annotations."eks\.amazonaws\.com/role-arn"="${EBS_CSI_ROLE_ARN}"

echo
echo "[INFO] Verify EBS CSI ServiceAccount"

kubectl get serviceaccount \
    ebs-csi-controller-sa \
    -n kube-system \
    -o jsonpath='{.metadata.annotations.eks\.amazonaws\.com/role-arn}'

echo

echo
echo "[INFO] Restart EBS CSI controller"

kubectl rollout restart \
    deployment/ebs-csi-controller \
    -n kube-system

echo
echo "[INFO] Wait for EBS CSI controller"

kubectl rollout status \
    deployment/ebs-csi-controller \
    -n kube-system \
    --timeout=300s

echo
echo "[INFO] Render StorageClass manifest"

cat > "${STORAGE_RUNTIME_DIR}/gp3-storageclass.yaml" <<'SC_EOF'
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: gp3
  annotations:
    storageclass.kubernetes.io/is-default-class: "true"
provisioner: ebs.csi.aws.com
volumeBindingMode: WaitForFirstConsumer
reclaimPolicy: Delete
parameters:
  type: gp3
SC_EOF

echo
echo "[INFO] Apply StorageClass"

kubectl apply \
    -f "${STORAGE_RUNTIME_DIR}/gp3-storageclass.yaml"

echo
echo "[INFO] Validate StorageClass"

kubectl get storageclass

echo
echo "======================================"
echo " AWS EBS CSI DEPLOYMENT COMPLETE"
echo "======================================"
echo
