#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AZURE_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
TF_DIR="${AZURE_ROOT}/aks/terraform/live/dev"

echo
echo "=================================================="
echo " VALIDATE AZURE AKS"
echo "=================================================="
echo

for cmd in az terraform kubectl; do
    command -v "${cmd}" >/dev/null 2>&1 || {
        echo "[ERROR] Required command unavailable: ${cmd}"
        exit 1
    }
done

az account show >/dev/null 2>&1 || {
    echo "[ERROR] Azure CLI is not authenticated"
    exit 1
}

SUBSCRIPTION_ID="${AZURE_SUBSCRIPTION_ID:-$(az account show --query id -o tsv)}"
export TF_VAR_subscription_id="${SUBSCRIPTION_ID}"

terraform -chdir="${TF_DIR}" init -input=false >/dev/null
terraform -chdir="${TF_DIR}" validate

RESOURCE_GROUP="$(terraform -chdir="${TF_DIR}" output -raw resource_group_name)"
CLUSTER_NAME="$(terraform -chdir="${TF_DIR}" output -raw cluster_name)"

echo
echo "[STEP] Azure AKS resource"
az aks show \
    --resource-group "${RESOURCE_GROUP}" \
    --name "${CLUSTER_NAME}" \
    --output table

echo
echo "[STEP] Kubernetes API"
kubectl get --raw='/readyz' --request-timeout=10s >/dev/null

echo
echo "[STEP] Nodes"
kubectl get nodes -o wide

NOT_READY="$(
    kubectl get nodes \
        -o jsonpath='{range .items[*]}{.metadata.name}{" "}{range .status.conditions[?(@.type=="Ready")]}{.status}{"\n"}{end}{end}' |
    awk '$2 != "True" {print $1}'
)"

if [[ -n "${NOT_READY}" ]]; then
    echo "[ERROR] AKS contains non-ready nodes:"
    echo "${NOT_READY}"
    exit 1
fi

echo
echo "[STEP] StorageClasses"
kubectl get storageclass

echo
echo "=================================================="
echo " AZURE AKS VALIDATION PASSED"
echo "=================================================="
