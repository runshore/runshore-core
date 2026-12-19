#!/usr/bin/env bash
# tools/azure/resume.sh
#
# Resumes an AKS cluster previously paused by tools/azure/pause.sh:
# restores every user-mode node pool to its exact prior size, read
# from the state file pause.sh wrote. System pools were never
# touched by pause.sh (Azure doesn't allow scaling them to 0), so
# there's nothing to restore for those.

set -euo pipefail

CLUSTER="${AZURE_CLUSTER:-database-assessment-platform-aks}"
RESOURCE_GROUP="${AZURE_RESOURCE_GROUP:-database-assessment-platform-rg}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
STATE_FILE="${ROOT_DIR}/runtime/state/azure_node_pool_state.json"

echo "=== Resuming AKS cluster: ${CLUSTER} (resource group: ${RESOURCE_GROUP}) ==="
echo

if ! command -v az >/dev/null 2>&1; then
    echo "[ERROR] az CLI not found."
    exit 1
fi

if [[ ! -f "${STATE_FILE}" ]]; then
    echo "[ERROR] No state file found at ${STATE_FILE}."
    echo "        Nothing to resume from -- has tools/azure/pause.sh been run?"
    exit 1
fi

if ! az aks show --name "${CLUSTER}" --resource-group "${RESOURCE_GROUP}" \
        >/dev/null 2>&1; then
    echo "[ERROR] Cluster ${CLUSTER} not found in resource group ${RESOURCE_GROUP}."
    exit 1
fi

echo "[INFO] Reading saved state from ${STATE_FILE}..."

POOL_NAMES="$(python3 -c "
import json
with open('${STATE_FILE}') as f:
    data = json.load(f)
for name in data.get('pools', {}):
    print(name)
")"

if [[ -z "${POOL_NAMES}" ]]; then
    echo "[ERROR] State file exists but has no pool data -- nothing to restore."
    exit 1
fi

for name in ${POOL_NAMES}; do
    size="$(python3 -c "
import json
with open('${STATE_FILE}') as f:
    data = json.load(f)
print(data['pools'].get('${name}', 0))
")"

    current_size="$(
        az aks nodepool show \
            --cluster-name "${CLUSTER}" --resource-group "${RESOURCE_GROUP}" \
            --name "${name}" --query "count" --output tsv 2>/dev/null || echo "NotFound"
    )"

    if [[ "${current_size}" == "NotFound" ]]; then
        echo "[WARN] Pool '${name}' no longer exists on this cluster -- skipping."
        continue
    fi

    if [[ "${current_size}" == "${size}" ]]; then
        echo "[OK] Pool '${name}' already at ${size}"
        continue
    fi

    echo "[SCALE] Pool '${name}': ${current_size} -> ${size}..."
    az aks nodepool scale \
        --cluster-name "${CLUSTER}" --resource-group "${RESOURCE_GROUP}" \
        --name "${name}" --node-count "${size}" \
        --no-wait
done

echo
echo "=== Resume requested (scaling runs in background). ==="
echo "Check progress with: az aks nodepool list --cluster-name ${CLUSTER} --resource-group ${RESOURCE_GROUP} -o table"
echo "Once nodes appear, verify with: kubectl get nodes -w"
