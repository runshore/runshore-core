#!/usr/bin/env bash
# tools/aws/resume.sh
#
# Resumes an EKS cluster previously paused by tools/aws/pause.sh:
# restores every managed node group to its exact prior scaling config
# (min/max/desired), read from the state file pause.sh wrote.

set -euo pipefail

CLUSTER="${AWS_CLUSTER:-database-assessment-platform-eks}"
REGION="${AWS_REGION:-eu-west-2}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
STATE_FILE="${ROOT_DIR}/runtime/state/aws_node_group_state.json"

echo "=== Resuming EKS cluster: ${CLUSTER} (${REGION}) ==="
echo

if ! command -v aws >/dev/null 2>&1; then
    echo "[ERROR] aws CLI not found."
    exit 1
fi

if [[ ! -f "${STATE_FILE}" ]]; then
    echo "[ERROR] No state file found at ${STATE_FILE}."
    echo "        Nothing to resume from -- has tools/aws/pause.sh been run?"
    exit 1
fi

if ! aws eks describe-cluster --name "${CLUSTER}" --region "${REGION}" \
        >/dev/null 2>&1; then
    echo "[ERROR] Cluster ${CLUSTER} not found in ${REGION}."
    exit 1
fi

echo "[INFO] Reading saved state from ${STATE_FILE}..."

GROUP_NAMES="$(python3 -c "
import json
with open('${STATE_FILE}') as f:
    data = json.load(f)
for name in data.get('nodegroups', {}):
    print(name)
")"

if [[ -z "${GROUP_NAMES}" ]]; then
    echo "[ERROR] State file exists but has no node group data -- nothing to restore."
    exit 1
fi

for group in ${GROUP_NAMES}; do
    read -r desired min max <<< "$(python3 -c "
import json
with open('${STATE_FILE}') as f:
    data = json.load(f)
g = data['nodegroups'].get('${group}', {})
print(g.get('desired', 0), g.get('min', 0), g.get('max', 1))
")"

    current_desired="$(
        aws eks describe-nodegroup \
            --cluster-name "${CLUSTER}" --nodegroup-name "${group}" --region "${REGION}" \
            --query "nodegroup.scalingConfig.desiredSize" \
            --output text 2>/dev/null || echo "NotFound"
    )"

    if [[ "${current_desired}" == "NotFound" ]]; then
        echo "[WARN] Node group '${group}' no longer exists on this cluster -- skipping."
        continue
    fi

    if [[ "${current_desired}" == "${desired}" ]]; then
        echo "[OK] Node group '${group}' already at ${desired}"
        continue
    fi

    echo "[SCALE] Node group '${group}': ${current_desired} -> ${desired} (min=${min}, max=${max})..."
    aws eks update-nodegroup-config \
        --cluster-name "${CLUSTER}" --nodegroup-name "${group}" --region "${REGION}" \
        --scaling-config minSize="${min}",maxSize="${max}",desiredSize="${desired}" \
        >/dev/null
done

echo
echo "=== Resumed. Waiting for nodes to become Ready... ==="
kubectl wait --for=condition=Ready nodes --all --timeout=300s 2>/dev/null \
    || echo "[WARN] Not all nodes reported Ready within 5 minutes -- check 'kubectl get nodes' manually."

echo
echo "[OK] Resume complete."
