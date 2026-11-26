#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GCP_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
TF_DIR="${GCP_ROOT}/gke/terraform/live/dev"

echo
echo "=================================================="
echo " GCP GKE DEPLOYMENT"
echo "=================================================="
echo

for cmd in gcloud terraform kubectl; do
    command -v "${cmd}" >/dev/null 2>&1 || {
        echo "[ERROR] Required command unavailable: ${cmd}"
        exit 1
    }
done

echo "[STEP 1] Validate GCP authentication"
gcloud auth list --filter=status:ACTIVE --format='value(account)' | grep -q . || {
    echo "[ERROR] No active gcloud authentication found"
    echo "[INFO] Run: gcloud auth login"
    exit 1
}

PROJECT_ID="${GCP_PROJECT_ID:-$(gcloud config get-value project 2>/dev/null)}"
if [[ -z "${PROJECT_ID}" || "${PROJECT_ID}" == "(unset)" ]]; then
    echo "[ERROR] GCP project is not configured"
    echo "[INFO] Set GCP_PROJECT_ID or run: gcloud config set project PROJECT_ID"
    exit 1
fi

export TF_VAR_project_id="${PROJECT_ID}"
echo "[OK] GCP project: ${PROJECT_ID}"

echo
echo "[STEP 2] Enable required GCP APIs"
gcloud services enable \
    compute.googleapis.com \
    container.googleapis.com \
    --project "${PROJECT_ID}"

echo
echo "[STEP 3] Validate Terraform configuration"
terraform -chdir="${TF_DIR}" fmt -check
terraform -chdir="${TF_DIR}" init -input=false
terraform -chdir="${TF_DIR}" validate

# Google can run out of machines in a zone (ZONE_RESOURCE_POOL_EXHAUSTED /
# GCE_STOCKOUT -- seen live in europe-west2, Oct 2026). Terraform only gives up
# after ~35 min. While the cluster builds, watch the node groups: if a zone keeps
# reporting no capacity for GKE_CAPACITY_GRACE seconds (default 5 min), stop
# Terraform cleanly (interrupt) and say what to do.
gke_capacity_errors() {  # zones with a no-capacity error in the last 10 minutes
    local prefix="gke-${GKE_CLUSTER_NAME:-database-assessment-platform-gke}"
    prefix="${prefix:0:20}"
    gcloud compute instance-groups managed list --project "${PROJECT_ID}" \
        --filter="name~^${prefix}" --format='value(name,zone.basename())' 2>/dev/null |
    while read -r mig zone; do
        [[ -n "${mig}" && -n "${zone}" ]] || continue
        gcloud compute instance-groups managed list-errors "${mig}" --zone "${zone}" --project "${PROJECT_ID}" \
            --limit 5 --format='value(timestamp,error.code)' 2>/dev/null </dev/null |
        python3 -c '
import sys, datetime
zone = sys.argv[1]
now = datetime.datetime.now(datetime.timezone.utc)
for line in sys.stdin:
    parts = line.split()
    if len(parts) < 2 or parts[1] not in ("ZONE_RESOURCE_POOL_EXHAUSTED", "GCE_STOCKOUT", "ZONE_RESOURCE_POOL_EXHAUSTED_WITH_DETAILS"):
        continue
    try:
        ts = datetime.datetime.fromisoformat(parts[0])
    except ValueError:
        continue
    if (now - ts).total_seconds() <= 600:
        print(zone); break
' "${zone}"
    done | sort -u
}

gke_apply_with_capacity_watch() {
    local grace="${GKE_CAPACITY_GRACE:-300}" every="${GKE_CAPACITY_INTERVAL:-60}" since="" zones tf rc=0
    terraform -chdir="${TF_DIR}" apply -auto-approve -input=false &
    tf=$!
    while kill -0 "${tf}" 2>/dev/null; do
        sleep "${every}"
        kill -0 "${tf}" 2>/dev/null || break
        # best effort: a failing check must never break the deploy
        zones="$(gke_capacity_errors 2>/dev/null | tr '\n' ' ' || true)"
        if [[ -z "${zones// /}" ]]; then since=""; continue; fi
        if [[ -z "${since}" ]]; then
            since="${SECONDS}"
            echo "[WARN] Google has no free machines in zone(s): ${zones}-- waiting up to $((grace / 60)) min for capacity"
        elif (( SECONDS - since >= grace )); then
            echo "[ERROR] Still no capacity in ${zones}after $((grace / 60)) min -- stopping the build now instead of waiting ~35 min."
            kill -INT "${tf}" 2>/dev/null || true          # Terraform stops cleanly and saves its state
            local i
            for ((i = 0; i < ${GKE_STOP_WAIT:-120}; i++)); do kill -0 "${tf}" 2>/dev/null || break; sleep 1; done
            kill -0 "${tf}" 2>/dev/null && kill -TERM "${tf}" 2>/dev/null
            wait "${tf}" 2>/dev/null || true
            echo "        This is Google's capacity in ${GCP_REGION:-this region}, not the platform."
            echo "        Next: press DESTROY on GCP, set another GCP_REGION in ADMIN (e.g. europe-west1), then DEPLOY again."
            return 1
        fi
    done
    wait "${tf}" || rc=$?
    return "${rc}"
}

echo
echo "[STEP 4] Converge GKE infrastructure (region ${GCP_REGION:-europe-west2})"
gke_apply_with_capacity_watch

CLUSTER_NAME="$(terraform -chdir="${TF_DIR}" output -raw cluster_name)"
REGION="$(terraform -chdir="${TF_DIR}" output -raw region)"

echo
echo "[STEP 5] Configure kubectl context"
gcloud container clusters get-credentials \
    "${CLUSTER_NAME}" \
    --region "${REGION}" \
    --project "${PROJECT_ID}"

echo
echo "[STEP 6] Wait for Kubernetes API"
for attempt in $(seq 1 60); do
    if kubectl get --raw='/readyz' --request-timeout=10s >/dev/null 2>&1; then
        echo "[OK] Kubernetes API reachable"
        break
    fi
    if [[ "${attempt}" -eq 60 ]]; then
        echo "[ERROR] Kubernetes API unavailable after deployment"
        exit 1
    fi
    echo "[INFO] Waiting for Kubernetes API (${attempt}/60)"
    sleep 10
done

echo
echo "[STEP 7] Validate GKE nodes"
kubectl wait --for=condition=Ready nodes --all --timeout=600s
kubectl get nodes -o wide

echo
echo "=================================================="
echo " GCP GKE DEPLOYMENT COMPLETE"
echo "=================================================="
