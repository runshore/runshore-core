#!/usr/bin/env bash
# tools/gcp/resume.sh
#
# Resumes a GKE cluster previously paused by tools/gcp/pause.sh:
# restores every node pool to the exact size it had before pausing
# (read from the state file pause.sh wrote), rather than a hardcoded
# guess. Much faster than a full orchestrator_gcp_deploy.sh run --
# the cluster/VPC/subnet were never destroyed, this just scales
# compute back up.

set -euo pipefail

PROJECT="${GCP_PROJECT:-database-assessment-platform}"
ZONE="${GCP_ZONE:-europe-west2}"
CLUSTER="${GCP_CLUSTER:-database-assessment-platform-gke}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
STATE_FILE="${ROOT_DIR}/runtime/state/gcp_node_pool_state.json"

echo "=== Resuming GKE cluster: ${CLUSTER} (${PROJECT} / ${ZONE}) ==="
echo

if ! command -v gcloud >/dev/null 2>&1; then
    echo "[ERROR] gcloud CLI not found."
    exit 1
fi

if [[ ! -f "${STATE_FILE}" ]]; then
    echo "[ERROR] No state file found at ${STATE_FILE}."
    echo "        Nothing to resume from -- has tools/gcp/pause.sh been run?"
    echo "        If you know the intended sizes, scale pools manually via:"
    echo "          gcloud container clusters resize ${CLUSTER} --node-pool=<name> --num-nodes=<n> --project=${PROJECT} --zone=${ZONE}"
    exit 1
fi

if ! gcloud container clusters describe "${CLUSTER}" \
        --project="${PROJECT}" --zone="${ZONE}" \
        >/dev/null 2>&1; then
    echo "[ERROR] Cluster ${CLUSTER} not found in ${PROJECT}/${ZONE}."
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

for pool in ${POOL_NAMES}; do
    size="$(python3 -c "
import json
with open('${STATE_FILE}') as f:
    data = json.load(f)
print(data['pools'].get('${pool}', 0))
")"

    current_size="$(
        gcloud container node-pools describe "${pool}" \
            --cluster="${CLUSTER}" --project="${PROJECT}" --zone="${ZONE}" \
            --format="value(initialNodeCount)" 2>/dev/null || echo "NotFound"
    )"

    if [[ "${current_size}" == "NotFound" ]]; then
        echo "[WARN] Pool '${pool}' no longer exists on this cluster -- skipping."
        continue
    fi

    if [[ "${current_size}" == "${size}" ]]; then
        echo "[OK] Pool '${pool}' already at ${size}"
        continue
    fi

    echo "[SCALE] Pool '${pool}': ${current_size} -> ${size}..."
    gcloud container clusters resize "${CLUSTER}" \
        --node-pool="${pool}" \
        --num-nodes="${size}" \
        --project="${PROJECT}" --zone="${ZONE}" \
        --quiet
done

echo
echo "=== Resumed. Waiting for nodes to become Ready... ==="
kubectl wait --for=condition=Ready nodes --all --timeout=300s 2>/dev/null \
    || echo "[WARN] Not all nodes reported Ready within 5 minutes -- check 'kubectl get nodes' manually."

echo
echo "[OK] Resume complete."
