#!/usr/bin/env bash
###############################################################################
# cleanup_gke_orphans.sh -- after the GKE cluster is gone, remove what
# Kubernetes left outside Terraform: UNATTACHED pvc-* disks and Kubernetes
# forwarding rules. Refuses while any platform GKE cluster still exists.
###############################################################################
set -uo pipefail
PREFIX="${PLATFORM_PREFIX:-database-assessment-platform}"
PROJECT="${GCP_PROJECT_ID:-$(gcloud config get-value project 2>/dev/null)}"
echo
echo "=================================================="
echo " GKE ORPHAN SWEEP (project ${PROJECT:-?})"
echo "=================================================="
[[ -n "${PROJECT}" && "${PROJECT}" != "(unset)" ]] || { echo "[WARN] no GCP project -- skipping"; exit 0; }
clusters="$(gcloud container clusters list --project "${PROJECT}" --filter="name~${PREFIX}" --format='value(name)' 2>/dev/null)"
if [[ -n "${clusters}" ]]; then
    echo "[SKIP] GKE cluster still exists (${clusters}) -- not sweeping"
    exit 0
fi
while read -r name zone; do
    [[ -n "${name}" ]] || continue
    echo "  delete unattached disk ${name} (${zone##*/})"
    gcloud compute disks delete "${name}" --zone "${zone##*/}" --project "${PROJECT}" --quiet >/dev/null 2>&1 \
        || echo "  [WARN] could not delete ${name}"
done < <(gcloud compute disks list --project "${PROJECT}" --filter='name~^pvc- AND -users:*' --format='value(name,zone)' 2>/dev/null)
while read -r name region; do
    [[ -n "${name}" ]] || continue
    echo "  delete Kubernetes forwarding rule ${name}"
    gcloud compute forwarding-rules delete "${name}" --region "${region##*/}" --project "${PROJECT}" --quiet >/dev/null 2>&1 \
        || echo "  [WARN] could not delete ${name}"
done < <(gcloud compute forwarding-rules list --project "${PROJECT}" --filter='description~kubernetes' --format='value(name,region)' 2>/dev/null)
echo "[OK] sweep complete"
exit 0
