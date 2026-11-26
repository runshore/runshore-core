#!/usr/bin/env bash
# tools/azure/pause.sh
#
# Pauses an AKS cluster to save cost: scales USER-mode node pools to
# 0. Cluster control plane, VPC, and config stay intact.
#
# IMPORTANT, Azure-specific: system-mode node pools CANNOT be scaled
# to 0 -- Azure requires at least 1 node in a system pool for the
# cluster to remain operable (kube-system workloads need somewhere to
# run). This script detects each pool's mode and only scales
# user-mode pools; system pools are reported and left alone. This is
# a genuine difference from GCP/AWS, which have no such restriction
# (see tools/gcp/pause.sh, tools/aws/pause.sh) -- don't copy this
# script's logic onto those providers or vice versa.
#
# Saves current sizes to a state file BEFORE scaling down, so
# resume.sh restores the exact prior configuration.
#
# Confirmed real values from this session's kubectl context:
#   Cluster:        database-assessment-platform-aks
#   Resource group: database-assessment-platform-rg
# Overridable via env vars.

set -euo pipefail

CLUSTER="${AZURE_CLUSTER:-database-assessment-platform-aks}"
RESOURCE_GROUP="${AZURE_RESOURCE_GROUP:-database-assessment-platform-rg}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
STATE_DIR="${ROOT_DIR}/runtime/state"
STATE_FILE="${STATE_DIR}/azure_node_pool_state.json"

mkdir -p "${STATE_DIR}"

echo "=== Pausing AKS cluster: ${CLUSTER} (resource group: ${RESOURCE_GROUP}) ==="
echo

if ! command -v az >/dev/null 2>&1; then
    echo "[ERROR] az CLI not found."
    exit 1
fi

if ! az aks show --name "${CLUSTER}" --resource-group "${RESOURCE_GROUP}" \
        >/dev/null 2>&1; then
    echo "[ERROR] Cluster ${CLUSTER} not found in resource group ${RESOURCE_GROUP} -- nothing to pause."
    exit 1
fi

echo "[INFO] Discovering node pools..."
POOL_INFO="$(
    az aks nodepool list \
        --cluster-name "${CLUSTER}" --resource-group "${RESOURCE_GROUP}" \
        --query "[].[name,mode,count]" --output tsv
)"

if [[ -z "${POOL_INFO}" ]]; then
    echo "[WARN] No node pools found -- nothing to pause."
    exit 0
fi

declare -A CURRENT_SIZES
declare -A POOL_MODES
ANY_NONZERO=false

while IFS=$'\t' read -r name mode count; do
    POOL_MODES["${name}"]="${mode}"
    CURRENT_SIZES["${name}"]="${count}"
    echo "[FOUND] Pool '${name}': mode=${mode} count=${count}"
    if [[ "${mode}" == "User" && "${count}" -gt 0 ]]; then
        ANY_NONZERO=true
    fi
done <<< "${POOL_INFO}"

echo

SYSTEM_POOLS_PRESENT=false
for name in "${!POOL_MODES[@]}"; do
    if [[ "${POOL_MODES[${name}]}" == "System" ]]; then
        SYSTEM_POOLS_PRESENT=true
        echo "[SKIP] Pool '${name}' is a System pool -- cannot scale to 0, leaving as-is (Azure requires >=1 node)."
    fi
done
if [[ "${SYSTEM_POOLS_PRESENT}" == "true" ]]; then
    echo "[NOTE] Some cost remains for system pool node(s) -- this is an Azure platform constraint, not a limitation of this script."
    echo
fi

if [[ "${ANY_NONZERO}" == "false" ]]; then
    echo "[OK] All user pools already at 0 (or none exist) -- cluster is already paused as far as this script can take it."
    if [[ -f "${STATE_FILE}" ]]; then
        echo "[INFO] Existing state file preserved: ${STATE_FILE}"
    else
        echo "[WARN] No state file found -- resume.sh won't know what size to restore to."
    fi
    exit 0
fi

echo "[INFO] Saving current user-pool sizes to ${STATE_FILE} before scaling down..."
{
    echo "{"
    echo "  \"cluster\": \"${CLUSTER}\","
    echo "  \"resource_group\": \"${RESOURCE_GROUP}\","
    echo "  \"pools\": {"
    first=true
    for name in "${!CURRENT_SIZES[@]}"; do
        if [[ "${POOL_MODES[${name}]}" != "User" ]]; then
            continue
        fi
        if [[ "${first}" == "true" ]]; then
            first=false
        else
            echo ","
        fi
        printf '    "%s": %s' "${name}" "${CURRENT_SIZES[${name}]}"
    done
    echo
    echo "  }"
    echo "}"
} > "${STATE_FILE}"

echo "[OK] State saved."
echo

for name in "${!CURRENT_SIZES[@]}"; do
    if [[ "${POOL_MODES[${name}]}" != "User" ]]; then
        continue
    fi
    count="${CURRENT_SIZES[${name}]}"
    if [[ "${count}" -eq 0 ]]; then
        echo "[SKIP] Pool '${name}' already at 0"
        continue
    fi
    echo "[SCALE] Pool '${name}': ${count} -> 0..."
    az aks nodepool scale \
        --cluster-name "${CLUSTER}" --resource-group "${RESOURCE_GROUP}" \
        --name "${name}" --node-count 0 \
        --no-wait
done

echo
echo "=== Pause requested for user pools (scaling runs in background -- check 'az aks nodepool list' for progress). ==="
echo "Run tools/azure/resume.sh to restore."
