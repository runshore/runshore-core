#!/usr/bin/env bash
###############################################################################
# platform/lib/cloud_capacity_check.sh <aws|azure|gcp>
#
# Runs before a cloud DEPLOY builds the cluster. The platform needs 3 worker
# nodes x 4 vCPU = 12 vCPU. New cloud accounts often allow fewer, and then
# Terraform fails half-way with a quota error and a half-built cluster. This
# checks the account's free vCPU quota first and stops with a clear message.
#   - cluster already exists        -> skipped (its nodes are already counted)
#   - quota cannot be read          -> [WARN], DEPLOY continues (never blocks
#                                      on a missing permission)
#   - free vCPU < needed            -> [ERROR] + where to request more, exit 1
# Read-only: never changes anything in the cloud account.
###############################################################################
set -uo pipefail

cloud="${1:-}"
NEED="${DBPLAT_CLUSTER_VCPUS:-12}"
CLUSTER="${DBPLAT_CLUSTER_NAME_PREFIX:-database-assessment-platform}"

say() { printf '%s\n' "$*"; }
ok_free() {   # ok_free <label> <limit> <used> <increase-hint>
    local label="$1" limit="${2%.*}" used="${3%.*}" hint="$4" free
    [[ "${limit}" =~ ^[0-9]+$ && "${used}" =~ ^[0-9]+$ ]] || { say "  [WARN] ${label}: quota not readable -- not checked"; return 0; }
    free=$(( limit - used ))
    if (( free >= NEED )); then
        say "  [OK] ${label}: ${free} vCPU free (limit ${limit}, in use ${used}) -- cluster needs ${NEED}"
        return 0
    fi
    say "  [ERROR] ${label}: only ${free} vCPU free (limit ${limit}, in use ${used}) -- the cluster needs ${NEED} (3 nodes x 4 vCPU)"
    say "          Ask the cloud provider for a higher limit: ${hint}"
    return 1
}

say "=================================================="
say " CPU QUOTA CHECK ($(printf '%s' "${cloud}" | tr '[:lower:]' '[:upper:]')) -- before building the cluster"
say "=================================================="
rc=0
case "${cloud}" in
aws)
    command -v aws >/dev/null 2>&1 || { say "  [WARN] aws CLI not found -- not checked"; exit 0; }
    REG="${AWS_REGION:-${AWS_DEFAULT_REGION:-$(aws configure get region 2>/dev/null)}}"
    REG="${REG:-eu-west-2}"
    if aws eks describe-cluster --region "${REG}" --name "${CLUSTER}-eks" >/dev/null 2>&1; then
        say "  [OK] cluster ${CLUSTER}-eks already exists -- check skipped"; exit 0; fi
    limit="$(aws service-quotas get-service-quota --region "${REG}" --service-code ec2 --quota-code L-1216C47A \
             --query 'Quota.Value' --output text 2>/dev/null || true)"
    used="$(aws ec2 describe-instances --region "${REG}" --filters Name=instance-state-name,Values=pending,running \
            --query 'Reservations[].Instances[].CpuOptions' --output json 2>/dev/null \
            | python3 -c 'import json,sys
try: print(sum(c.get("CoreCount",0)*c.get("ThreadsPerCore",1) for c in json.load(sys.stdin)))
except Exception: print("")' 2>/dev/null || true)"
    ok_free "AWS ${REG} On-Demand Standard instances" "${limit}" "${used}" \
        "https://console.aws.amazon.com/servicequotas/home/services/ec2/quotas/L-1216C47A (region ${REG})" || rc=1
    ;;
azure)
    command -v az >/dev/null 2>&1 || { say "  [WARN] az CLI not found -- not checked"; exit 0; }
    LOC="${AZURE_LOCATION:-uksouth}"
    if az aks show -g "${CLUSTER}-rg" -n "${CLUSTER}-aks" >/dev/null 2>&1; then
        say "  [OK] cluster ${CLUSTER}-aks already exists -- check skipped"; exit 0; fi
    usage="$(az vm list-usage --location "${LOC}" -o json 2>/dev/null || true)"
    for q in "cores|Azure ${LOC} total regional vCPUs" "standardDSv5Family|Azure ${LOC} DSv5 family vCPUs (Standard_D4s_v5)"; do
        key="${q%%|*}"; label="${q#*|}"
        read -r limit used < <(printf '%s' "${usage}" | python3 -c '
import json, sys
try:
    for u in json.load(sys.stdin):
        if u["name"]["value"] == sys.argv[1]:
            print(u["limit"], u["currentValue"]); break
    else: print("", "")
except Exception: print("", "")' "${key}" 2>/dev/null || echo " ")
        ok_free "${label}" "${limit:-}" "${used:-}" \
            "Azure portal -> Subscriptions -> Usage + quotas -> ${LOC} -> request an increase" || rc=1
    done
    ;;
gcp)
    command -v gcloud >/dev/null 2>&1 || { say "  [WARN] gcloud not found -- not checked"; exit 0; }
    REG="${GCP_REGION:-europe-west2}"
    PRJ="${GCP_PROJECT:-$(gcloud config get-value project 2>/dev/null)}"
    [[ -n "${PRJ}" && "${PRJ}" != "(unset)" ]] || { say "  [WARN] GCP project unknown -- not checked"; exit 0; }
    if gcloud container clusters describe "${CLUSTER}-gke" --region "${REG}" --project "${PRJ}" >/dev/null 2>&1; then
        say "  [OK] cluster ${CLUSTER}-gke already exists -- check skipped"; exit 0; fi
    pick() { python3 -c '
import json, sys
try:
    for q in json.load(sys.stdin).get("quotas", []):
        if q.get("metric") == sys.argv[1]:
            print(int(q["limit"]), int(q["usage"])); break
    else: print("", "")
except Exception: print("", "")' "$1"; }
    read -r limit used < <(gcloud compute regions describe "${REG}" --project "${PRJ}" --format=json 2>/dev/null | pick CPUS || echo " ")
    ok_free "GCP ${REG} CPUs" "${limit:-}" "${used:-}" \
        "https://console.cloud.google.com/iam-admin/quotas?project=${PRJ} (CPUs, ${REG})" || rc=1
    read -r limit used < <(gcloud compute project-info describe --project "${PRJ}" --format=json 2>/dev/null | pick CPUS_ALL_REGIONS || echo " ")
    ok_free "GCP all-regions CPUs" "${limit:-}" "${used:-}" \
        "https://console.cloud.google.com/iam-admin/quotas?project=${PRJ} (CPUs (all regions))" || rc=1
    ;;
*)
    say "usage: cloud_capacity_check.sh <aws|azure|gcp>"; exit 2 ;;
esac
if [[ ${rc} -ne 0 ]]; then
    say "[ERROR] Not enough CPU quota to build the cluster -- nothing was created. Raise the limit above, then DEPLOY again."
    exit 1
fi
say "[OK] CPU quota sufficient"
exit 0
