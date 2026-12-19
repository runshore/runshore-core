#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GCP_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
TF_DIR="${GCP_ROOT}/gke/terraform/live/dev"

echo
echo "=================================================="
echo " VALIDATE GCP GKE"
echo "=================================================="
echo

for cmd in gcloud terraform kubectl; do
    command -v "${cmd}" >/dev/null 2>&1 || {
        echo "[ERROR] Required command unavailable: ${cmd}"
        exit 1
    }
done

PROJECT_ID="${GCP_PROJECT_ID:-$(gcloud config get-value project 2>/dev/null)}"
[[ -n "${PROJECT_ID}" && "${PROJECT_ID}" != "(unset)" ]] || {
    echo "[ERROR] GCP project unavailable"
    exit 1
}
export TF_VAR_project_id="${PROJECT_ID}"

terraform -chdir="${TF_DIR}" init -input=false >/dev/null
terraform -chdir="${TF_DIR}" validate

CLUSTER_NAME="$(terraform -chdir="${TF_DIR}" output -raw cluster_name)"
REGION="$(terraform -chdir="${TF_DIR}" output -raw region)"

gcloud container clusters describe \
    "${CLUSTER_NAME}" \
    --region "${REGION}" \
    --project "${PROJECT_ID}" \
    --format='table(name,status,currentMasterVersion,location)'

kubectl get --raw='/readyz' --request-timeout=10s >/dev/null
kubectl get nodes -o wide
kubectl get storageclass

NOT_READY="$(
    kubectl get nodes \
      -o jsonpath='{range .items[*]}{.metadata.name}{" "}{range .status.conditions[?(@.type=="Ready")]}{.status}{"\n"}{end}{end}' |
    awk '$2 != "True" {print $1}'
)"

if [[ -n "${NOT_READY}" ]]; then
    echo "[ERROR] GKE contains non-ready nodes:"
    echo "${NOT_READY}"
    exit 1
fi

echo
echo "=================================================="
echo " GCP GKE VALIDATION PASSED"
echo "=================================================="
