#!/usr/bin/env bash
# tools/gcp/pause.sh
#
# Pauses a GKE cluster to save cost WITHOUT destroying it: scales every
# node pool to 0. The cluster control plane, VPC, subnet, and all
# config stay intact -- resume.sh brings the same node pools back to
# their exact prior sizes, much faster than a full
# orchestrator_gcp_deploy.sh run (no cluster/VPC/subnet recreation
# needed, just the node pool scaling back up).
#
# This is the real cloud equivalent of tools/docker/stop.sh and
# tools/lima/stop.sh -- a cheap, reversible pause -- since GKE has no
# literal "stop the cluster" primitive the way a local VM does. Node
# pool nodes are Compute Engine instances and are the overwhelming
# majority of a GKE cluster's cost; the control plane itself is
# comparatively minor (small or zero cost depending on the cluster
# tier).
#
# Saves current node pool sizes to a state file BEFORE scaling to 0,
# so resume.sh restores the exact prior configuration rather than a
# hardcoded guess -- this matters if pools were ever resized manually
# or by the cluster autoscaler.
#
# Confirmed real values from this session's live GKE work:
#   Project: database-assessment-platform
#   Zone:    europe-west2
#   Cluster: database-assessment-platform-gke
# Overridable via env vars for use against a different cluster.

set -euo pipefail

PROJECT="${GCP_PROJECT:-database-assessment-platform}"
ZONE="${GCP_ZONE:-europe-west2}"
CLUSTER="${GCP_CLUSTER:-database-assessment-platform-gke}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
STATE_DIR="${ROOT_DIR}/runtime/state"
STATE_FILE="${STATE_DIR}/gcp_node_pool_state.json"

mkdir -p "${STATE_DIR}"

echo "=== Pausing GKE cluster: ${CLUSTER} (${PROJECT} / ${ZONE}) ==="
echo

if ! command -v gcloud >/dev/null 2>&1; then
    echo "[ERROR] gcloud CLI not found."
    exit 1
fi

if ! gcloud container clusters describe "${CLUSTER}" \
        --project="${PROJECT}" --zone="${ZONE}" \
        >/dev/null 2>&1; then
    echo "[ERROR] Cluster ${CLUSTER} not found in ${PROJECT}/${ZONE} -- nothing to pause."
    exit 1
fi

echo "[INFO] Discovering node pools..."
POOL_NAMES="$(
    gcloud container node-pools list \
        --cluster="${CLUSTER}" --project="${PROJECT}" --zone="${ZONE}" \
        --format="value(name)"
)"

if [[ -z "${POOL_NAMES}" ]]; then
    echo "[WARN] No node pools found -- nothing to pause."
    exit 0
fi

# Build the state JSON incrementally. If a prior state file already
# exists and this run finds every pool already at 0, we deliberately
# do NOT overwrite it -- that would replace a real prior size with 0,
# making resume.sh restore to zero. This makes pause.sh safe to run
# twice in a row.
declare -A CURRENT_SIZES
ANY_NONZERO=false

for pool in ${POOL_NAMES}; do
    size="$(
        gcloud container node-pools describe "${pool}" \
            --cluster="${CLUSTER}" --project="${PROJECT}" --zone="${ZONE}" \
            --format="value(initialNodeCount)"
    )"
    CURRENT_SIZES["${pool}"]="${size}"
    echo "[FOUND] Pool '${pool}': current size ${size}"
    if [[ "${size}" -gt 0 ]]; then
        ANY_NONZERO=true
    fi
done

echo

if [[ "${ANY_NONZERO}" == "false" ]]; then
    echo "[OK] All node pools already at 0 -- cluster is already paused."
    if [[ -f "${STATE_FILE}" ]]; then
        echo "[INFO] Existing state file preserved: ${STATE_FILE}"
    else
        echo "[WARN] No state file found -- resume.sh won't know what size to restore to."
        echo "        If you know the intended size, set it manually before running resume.sh,"
        echo "        or re-scale a pool above 0 and re-run pause.sh to capture it first."
    fi
    exit 0
fi

echo "[INFO] Saving current sizes to ${STATE_FILE} before scaling down..."
{
    echo "{"
    echo "  \"project\": \"${PROJECT}\","
    echo "  \"zone\": \"${ZONE}\","
    echo "  \"cluster\": \"${CLUSTER}\","
    echo "  \"pools\": {"
    first=true
    for pool in "${!CURRENT_SIZES[@]}"; do
        if [[ "${first}" == "true" ]]; then
            first=false
        else
            echo ","
        fi
        printf '    "%s": %s' "${pool}" "${CURRENT_SIZES[${pool}]}"
    done
    echo
    echo "  }"
    echo "}"
} > "${STATE_FILE}"

echo "[OK] State saved."
echo

for pool in "${!CURRENT_SIZES[@]}"; do
    size="${CURRENT_SIZES[${pool}]}"
    if [[ "${size}" -eq 0 ]]; then
        echo "[SKIP] Pool '${pool}' already at 0"
        continue
    fi
    echo "[SCALE] Pool '${pool}': ${size} -> 0..."
    gcloud container clusters resize "${CLUSTER}" \
        --node-pool="${pool}" \
        --num-nodes=0 \
        --project="${PROJECT}" --zone="${ZONE}" \
        --quiet
done

echo
echo "=== Paused. Node pools scaled to 0 -- control plane and config intact. ==="
echo "Run tools/gcp/resume.sh to restore."
