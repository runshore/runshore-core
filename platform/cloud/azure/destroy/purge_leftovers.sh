#!/usr/bin/env bash
###############################################################################
# platform/cloud/azure/destroy/purge_leftovers.sh
# Called by the Azure destroy (before its verify loop). Deletes EVERY resource
# group left in the subscription, whatever its name -- the platform group,
# AKS node groups (MC_*) and the dbplat-demo-rg demo host -- so nothing keeps
# billing. Deletion runs in the background (--no-wait); the destroy's verify
# step (validation/check_clean.sh) waits until it has really finished.
# Never deleted: NetworkWatcherRG, DefaultResourceGroup-*, cloud-shell-storage-*,
# a Terraform state resource group (backend "azurerm"), anything tagged
# keep=true, and the group of the VM this runs on.
###############################################################################
set -uo pipefail
ROOT_DIR="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)}"
# shellcheck disable=SC1091
source "${ROOT_DIR}/platform/cloud/azure/destroy/azure_exempt.sh"
command -v az >/dev/null 2>&1 || { echo "[WARN] az CLI not available -- nothing removed"; exit 0; }
az account show >/dev/null 2>&1 || { echo "[WARN] Azure CLI not logged in -- nothing removed"; exit 0; }

echo
echo "=================================================="
echo " REMOVE EVERYTHING LEFT THAT BILLS (subscription $(az account show --query name -o tsv 2>/dev/null))"
echo "=================================================="
SELF_RG="$(curl -s --max-time 1 -H Metadata:true \
    'http://169.254.169.254/metadata/instance/compute/resourceGroupName?api-version=2021-02-01&format=text' 2>/dev/null || true)"
[[ "${SELF_RG}" =~ ^[A-Za-z0-9._()-]+$ ]] || SELF_RG=""
[[ -n "${SELF_RG}" ]] && echo "  [INFO] running on a VM in ${SELF_RG} -- that group is kept"
EXEMPT="$(azure_exempt_groups "${ROOT_DIR}" | sed '/^$/d' | paste -sd'|' -)"

groups="$(az group list --query '[].name' -o tsv 2>/dev/null)"
# Ordinary groups first (deleting an AKS cluster's group also removes its MC_ group),
# then any MC_ group left orphaned.
for pass in normal mc; do
    while read -r g; do
        [[ -n "${g}" ]] || continue
        if [[ "${pass}" == normal && "${g}" == MC_* ]] || [[ "${pass}" == mc && "${g}" != MC_* ]]; then continue; fi
        if [[ "${g}" =~ ^(${EXEMPT})$ ]]; then echo "  [KEEP] ${g}"; continue; fi
        if [[ -n "${SELF_RG}" && "$(tr '[:upper:]' '[:lower:]' <<<"${g}")" == "$(tr '[:upper:]' '[:lower:]' <<<"${SELF_RG}")" ]]; then echo "  [KEEP] ${g} (this VM)"; continue; fi
        if az group delete --name "${g}" --yes --no-wait >/dev/null 2>&1; then
            echo "  [OK] deletion requested: ${g}"
        else
            echo "  [WARN] could not request deletion of ${g} (the check below will report it)"
        fi
    done <<<"${groups}"
done
echo "[OK] removal requested -- the verify step waits until Azure has finished"
exit 0
