#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AZURE_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
TF_DIR="${AZURE_ROOT}/aks/terraform/live/dev"

echo
echo "=================================================="
echo " DESTROY AZURE AKS"
echo "=================================================="
echo

for cmd in az terraform; do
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

terraform -chdir="${TF_DIR}" init -input=false

# Terraform destroy; recover when Azure refuses (e.g. the AKS cluster stuck in
# a Failed state): delete the AKS cluster directly, wait, retry.
# Same contract as GCP destroy_gke.sh and AWS destroy_eks.sh.
# Waits are ${CLOUD_DESTROY_WAIT:-60}s.
aks_destroy_with_recovery() {
    local i c st rg="${AZURE_RESOURCE_GROUP_NAME:-database-assessment-platform-rg}"
    _try_show() { local ok="$1" bad="$2" out; shift 2
        if out="$("$@" 2>&1)"; then echo "${ok}"; else echo "${bad}: $(printf '%s\n' "${out}" | grep -v '^[[:space:]]*$' | tail -1)"; fi; }
    for i in 1 2 3; do
        terraform -chdir="${TF_DIR}" destroy -auto-approve -input=false && return 0
        echo "[WARN] terraform destroy failed (try ${i}/3)"
        (( i < 3 )) || break
        echo "[STEP] Recover: delete the AKS cluster directly, then retry"
        for c in $(az aks list -g "${rg}" --query '[].name' -o tsv 2>/dev/null); do
            st="$(az aks show -g "${rg}" -n "${c}" --query provisioningState -o tsv 2>/dev/null || true)"
            echo "[INFO] AKS ${c}: ${st:-unknown}"
            _try_show "[OK] AKS ${c} deleted" "[WARN] AKS ${c} delete refused" az aks delete -g "${rg}" -n "${c}" --yes
        done
        sleep "${CLOUD_DESTROY_WAIT:-60}"
    done
    echo "[ERROR] Azure still refuses to destroy the AKS platform -- terraform's reason is above."
    echo "        Check https://azure.status.microsoft for an outage in your region. Press DESTROY again in 15-30 min."
    return 1
}

echo
echo "[STEP] Destroy Terraform-managed AKS platform"
aks_destroy_with_recovery

echo
echo "[STEP] Verify resource group removal"

RESOURCE_GROUP="${AZURE_RESOURCE_GROUP_NAME:-database-assessment-platform-rg}"

if az group exists --name "${RESOURCE_GROUP}" | grep -qx true; then
    echo "[ERROR] Azure resource group still exists: ${RESOURCE_GROUP}"
    exit 1
fi

echo "[OK] Azure resource group absent"

echo
echo "=================================================="
echo " AZURE AKS DESTROY COMPLETE"
echo "=================================================="
