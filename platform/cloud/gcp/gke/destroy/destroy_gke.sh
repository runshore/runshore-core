#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GCP_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
TF_DIR="${GCP_ROOT}/gke/terraform/live/dev"

echo
echo "=================================================="
echo " DESTROY GCP GKE & CORE STORAGE"
echo "=================================================="
echo

for cmd in gcloud terraform; do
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

# Delete the GKE cluster; recover when GKE refuses ("INTERNAL: Failed to delete
# cluster" -- e.g. a node died and the node pool is stuck STOPPING): delete the
# node pools, the node machines behind them and any stuck node VM (that stops
# the billing), then retry. Waits are ${GKE_DELETE_WAIT:-60}s.
delete_gke_cluster() {
    local name="$1" region="$2" i pool url zone mig
    # run a step; on failure print the cloud's own reason (last line of its error)
    _try_show() { local ok="$1" bad="$2" out; shift 2
        if out="$("$@" 2>&1)"; then echo "${ok}"; else echo "${bad}: $(printf '%s\n' "${out}" | grep -v '^[[:space:]]*$' | tail -1)"; fi; }
    exists() { gcloud container clusters describe "${name}" --region "${region}" >/dev/null 2>&1; }
    if ! exists; then echo "[OK] Cluster already gone"; return 0; fi
    for i in 1 2; do
        gcloud container clusters delete "${name}" --region "${region}" --quiet && { echo "[OK] Cluster deleted"; return 0; }
        exists || { echo "[OK] Cluster deleted"; return 0; }
        echo "[WARN] GKE refused the delete (try ${i}/2)"
    done
    echo "[INFO] Cluster status: $(gcloud container clusters describe "${name}" --region "${region}" --format='value(status)' 2>/dev/null)"
    echo "[STEP 3b] Recover: delete the node pools, then the node machines behind them"
    for pool in $(gcloud container node-pools list --cluster "${name}" --region "${region}" --format='value(name)' 2>/dev/null); do
        for url in $(gcloud container node-pools describe "${pool}" --cluster "${name}" --region "${region}" \
                       --format='value(instanceGroupUrls)' 2>/dev/null | tr ';,' '  '); do
            zone="$(printf '%s' "${url}" | sed -n 's#.*/zones/\([^/]*\)/.*#\1#p')"
            mig="${url##*/}"
            [[ -n "${zone}" && -n "${mig}" ]] || continue
            echo "[INFO] node machines: ${mig} (${zone})"
            _try_show "[OK] deleted node machines ${mig}" "[WARN] could not delete ${mig}" \
                gcloud compute instance-groups managed delete "${mig}" --zone "${zone}" --quiet
        done
        _try_show "[OK] node pool ${pool} deleted" "[WARN] node pool ${pool} delete refused" \
            gcloud container node-pools delete "${pool}" --cluster "${name}" --region "${region}" --quiet
    done
    # a dead node can stay STOPPING and block everything -- delete the VMs themselves
    gcloud compute instances list --filter="labels.goog-k8s-cluster-name=${name}" \
        --format='value(name,zone.basename())' 2>/dev/null | while read -r vm zone; do
        [[ -n "${vm}" && -n "${zone}" ]] || continue
        _try_show "[OK] deleted node VM ${vm} (${zone})" "[WARN] could not delete node VM ${vm} (${zone})" \
            gcloud compute instances delete "${vm}" --zone "${zone}" --quiet </dev/null
    done
    for i in 1 2 3; do
        sleep "${GKE_DELETE_WAIT:-60}"
        gcloud container clusters delete "${name}" --region "${region}" --quiet >/dev/null 2>&1 && { echo "[OK] Cluster deleted (after recovery)"; return 0; }
        exists || { echo "[OK] Cluster deleted (after recovery)"; return 0; }
        echo "[WARN] cluster delete still refused (retry ${i}/3)"
    done
    echo "[ERROR] GKE still refuses to delete ${name} (status: $(gcloud container clusters describe "${name}" --region "${region}" --format='value(status)' 2>/dev/null))."
    echo "        Node machines left: $(gcloud compute instances list --filter="labels.goog-k8s-cluster-name=${name}" --format='value(name)' 2>/dev/null | wc -l | tr -d ' ') (0 = compute billing stopped)."
    echo "        Check https://status.cloud.google.com for an outage in ${region}. Press DESTROY again in 15-30 min;"
    echo "        if it persists, raise a free billing case (Console -> Support -> Billing) to have the cluster removed."
    return 1
}

# Default platform naming fallback if terraform output cannot find them
PREFIX="database-assessment-platform"

terraform -chdir="${TF_DIR}" init -input=false

echo
echo "[STEP 1] Read resource names from Terraform state"
echo

CLUSTER_NAME="$(terraform -chdir="${TF_DIR}" output -raw cluster_name 2>/dev/null || true)"
REGION="$(terraform -chdir="${TF_DIR}" output -raw region 2>/dev/null || true)"
SUBNET_NAME="$(terraform -chdir="${TF_DIR}" output -raw subnet_name 2>/dev/null || true)"
NETWORK_NAME="$(terraform -chdir="${TF_DIR}" output -raw network_name 2>/dev/null || true)"

echo "[INFO] Cluster : ${CLUSTER_NAME:-<none in state>}"
echo "[INFO] Region  : ${REGION:-<none in state>}"
echo "[INFO] Subnet  : ${SUBNET_NAME:-<none in state>}"
echo "[INFO] Network : ${NETWORK_NAME:-<none in state>}"

# (Buckets are removed by purge_leftovers.sh at the end; KEEP_BACKUPS=1 keeps backups.)

if [[ -z "${CLUSTER_NAME}" && -z "${SUBNET_NAME}" && -z "${NETWORK_NAME}" ]]; then
    echo
    echo "[OK] Terraform state has no networking/compute to destroy."
else
    echo
    echo "[STEP 3] Delete GKE cluster (and its node pool, instances, disks)"
    echo

    if [[ -n "${CLUSTER_NAME}" ]]; then
        delete_gke_cluster "${CLUSTER_NAME}" "${REGION}" || exit 1
    else
        echo "[INFO] No cluster name in state -- skipping"
    fi

    echo
    echo "[STEP 4] Delete subnet"
    echo

    if [[ -n "${SUBNET_NAME}" ]]; then
        if gcloud compute networks subnets describe "${SUBNET_NAME}" --region "${REGION}" >/dev/null 2>&1; then
            gcloud compute networks subnets delete "${SUBNET_NAME}" --region "${REGION}" --quiet
            echo "[OK] Subnet deleted"
        else
            echo "[OK] Subnet already gone"
        fi
    else
        echo "[INFO] No subnet name in state -- skipping"
    fi

    echo
    echo "[STEP 5] Delete VPC network"
    echo

    if [[ -n "${NETWORK_NAME}" ]]; then
        if gcloud compute networks describe "${NETWORK_NAME}" >/dev/null 2>&1; then
            gcloud compute networks delete "${NETWORK_NAME}" --quiet
            echo "[OK] Network deleted"
        else
            echo "[OK] Network already gone"
        fi
    else
        echo "[INFO] No network name in state -- skipping"
    fi

fi

echo
echo "[STEP 6] Reconcile Terraform state (removes only what no longer exists in GCP)"
echo
bash "${SCRIPT_DIR}/reconcile_state.sh"


# Final step: remove EVERY other cost-bearing resource left in the project
# (demo VM, buckets, images, Kubernetes load balancers, PVC disks...) and
# fail the destroy if anything still bills. See purge_leftovers.sh.
bash "${SCRIPT_DIR}/purge_leftovers.sh"

echo
echo "=================================================="
echo " GCP GKE & STORAGE DESTROY COMPLETE"
echo "=================================================="

