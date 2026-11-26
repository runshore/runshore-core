#!/usr/bin/env bash
# tools/aws/pause.sh
#
# Pauses an EKS cluster to save cost: scales every managed node group
# to 0 (minSize=0, desiredSize=0). Cluster control plane, VPC, and
# config stay intact. EKS managed node groups have no restriction
# against scaling to 0 -- unlike Azure AKS's system pool (see
# tools/azure/pause.sh), so this is a straightforward mirror of
# tools/gcp/pause.sh's approach.
#
# Saves current sizes to a state file BEFORE scaling down, so
# resume.sh restores the exact prior configuration.
#
# Confirmed real values from this session's kubectl context:
#   Cluster: database-assessment-platform-eks
#   Region:  eu-west-2
# Overridable via env vars.

set -euo pipefail

CLUSTER="${AWS_CLUSTER:-database-assessment-platform-eks}"
REGION="${AWS_REGION:-eu-west-2}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
STATE_DIR="${ROOT_DIR}/runtime/state"
STATE_FILE="${STATE_DIR}/aws_node_group_state.json"

mkdir -p "${STATE_DIR}"

echo "=== Pausing EKS cluster: ${CLUSTER} (${REGION}) ==="
echo

if ! command -v aws >/dev/null 2>&1; then
    echo "[ERROR] aws CLI not found."
    exit 1
fi

if ! aws eks describe-cluster --name "${CLUSTER}" --region "${REGION}" \
        >/dev/null 2>&1; then
    echo "[ERROR] Cluster ${CLUSTER} not found in ${REGION} -- nothing to pause."
    exit 1
fi

echo "[INFO] Discovering managed node groups..."
GROUP_NAMES="$(
    aws eks list-nodegroups --cluster-name "${CLUSTER}" --region "${REGION}" \
        --query "nodegroups[]" --output text
)"

if [[ -z "${GROUP_NAMES}" ]]; then
    echo "[WARN] No node groups found -- nothing to pause."
    exit 0
fi

declare -A CURRENT_SIZES
declare -A CURRENT_MIN
declare -A CURRENT_MAX
ANY_NONZERO=false

for group in ${GROUP_NAMES}; do
    read -r desired min max <<< "$(
        aws eks describe-nodegroup \
            --cluster-name "${CLUSTER}" --nodegroup-name "${group}" --region "${REGION}" \
            --query "nodegroup.scalingConfig.[desiredSize,minSize,maxSize]" \
            --output text
    )"
    CURRENT_SIZES["${group}"]="${desired}"
    CURRENT_MIN["${group}"]="${min}"
    CURRENT_MAX["${group}"]="${max}"
    echo "[FOUND] Node group '${group}': desired=${desired} min=${min} max=${max}"
    if [[ "${desired}" -gt 0 ]]; then
        ANY_NONZERO=true
    fi
done

echo

if [[ "${ANY_NONZERO}" == "false" ]]; then
    echo "[OK] All node groups already at 0 -- cluster is already paused."
    if [[ -f "${STATE_FILE}" ]]; then
        echo "[INFO] Existing state file preserved: ${STATE_FILE}"
    else
        echo "[WARN] No state file found -- resume.sh won't know what size to restore to."
    fi
    exit 0
fi

echo "[INFO] Saving current config to ${STATE_FILE} before scaling down..."
{
    echo "{"
    echo "  \"cluster\": \"${CLUSTER}\","
    echo "  \"region\": \"${REGION}\","
    echo "  \"nodegroups\": {"
    first=true
    for group in "${!CURRENT_SIZES[@]}"; do
        if [[ "${first}" == "true" ]]; then
            first=false
        else
            echo ","
        fi
        printf '    "%s": {"desired": %s, "min": %s, "max": %s}' \
            "${group}" "${CURRENT_SIZES[${group}]}" "${CURRENT_MIN[${group}]}" "${CURRENT_MAX[${group}]}"
    done
    echo
    echo "  }"
    echo "}"
} > "${STATE_FILE}"

echo "[OK] State saved."
echo

for group in "${!CURRENT_SIZES[@]}"; do
    desired="${CURRENT_SIZES[${group}]}"
    if [[ "${desired}" -eq 0 ]]; then
        echo "[SKIP] Node group '${group}' already at 0"
        continue
    fi
    echo "[SCALE] Node group '${group}': ${desired} -> 0..."
    # minSize must be lowered to 0 too, not just desiredSize -- EKS
    # rejects a desiredSize below the current minSize.
    aws eks update-nodegroup-config \
        --cluster-name "${CLUSTER}" --nodegroup-name "${group}" --region "${REGION}" \
        --scaling-config minSize=0,maxSize="${CURRENT_MAX[${group}]}",desiredSize=0 \
        >/dev/null
done

echo
echo "=== Paused. Node groups scaled to 0 -- control plane and config intact. ==="
echo "Run tools/aws/resume.sh to restore."
