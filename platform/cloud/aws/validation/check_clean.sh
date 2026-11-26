#!/usr/bin/env bash
###############################################################################
# check_aws_resources.sh -- one read-only check for anything the platform may
# have left behind in AWS (anything that costs money or blocks a redeploy).
#
# Usage:  bash check_aws_resources.sh                 region resolved like the platform/AWS CLI
#         bash check_aws_resources.sh ap-northeast-1  one explicit region
#         bash check_aws_resources.sh --all-regions   every enabled region in the account
# Region resolution (first match wins, source is printed):
#   argument > AWS_REGION > AWS_DEFAULT_REGION > shared/env/platform.env
#   > AWS CLI profile (aws configure get region) > eu-west-2
# Exit:   0 = clean, 1 = resources found, 2 = cannot reach AWS
#
# Covers what earlier checkers missed: ANY non-default VPC (not just names
# starting "platform"), classic ELBs, ALL unattached EBS volumes, NAT gateways,
# Elastic IPs, plus a still-running destroy and stale Terraform state.
# Never modifies anything.
###############################################################################
set -uo pipefail

# Repository root: REPO_ROOT, else four levels up when installed at
# platform/cloud/aws/validation/, else the script's own folder.
_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -n "${REPO_ROOT:-}" ]]; then REPO="${REPO_ROOT}"
elif [[ -d "${_here}/../../../../platform" ]]; then REPO="$(cd "${_here}/../../../.." && pwd)"
else REPO="${_here}"; fi

###############################################################################
# --all-regions: run this same check once per enabled region, report overall.
###############################################################################
if [[ "${1:-}" == "--all-regions" ]]; then
    regions="$(aws ec2 describe-regions --region "${AWS_REGION:-${AWS_DEFAULT_REGION:-us-east-1}}" \
        --query 'Regions[].RegionName' --output text 2>/dev/null | tr '\t' '\n' | sort)"
    [[ -n "${regions}" ]] || { echo "[ERROR] Cannot list AWS regions (credentials/network)."; exit 2; }
    dirty=()
    first=1
    while IFS= read -r r; do
        [[ -n "${r}" ]] || continue
        # Global services (IAM, S3) are reported once, in the first region.
        if SKIP_GLOBAL=$((1 - first)) REPO_ROOT="${REPO}" bash "${BASH_SOURCE[0]}" "${r}"; then :; else
            rc=$?; [[ "${rc}" == "2" ]] && exit 2
            dirty+=("${r}")
        fi
        first=0
    done <<< "${regions}"
    echo
    echo "################################################################"
    if [[ "${#dirty[@]}" -eq 0 ]]; then
        echo "ALL REGIONS CLEAN ($(printf '%s\n' "${regions}" | wc -l | tr -d ' ') regions checked)"
        exit 0
    fi
    echo "RESOURCES FOUND IN: ${dirty[*]}"
    exit 1
fi

###############################################################################
# Region resolution -- same order as the AWS CLI, plus the platform's setting.
###############################################################################
platform_region() {
    local f="${REPO}/shared/env/platform.env"
    [[ -f "${f}" ]] || return 0
    sed -nE 's/^[[:space:]]*(export[[:space:]]+)?AWS_(DEFAULT_)?REGION=["'"'"']?(\$\{AWS_(DEFAULT_)?REGION:-)?([a-z0-9-]+).*/\5/p' "${f}" | head -1
}
if [[ -n "${1:-}" ]];                then REGION="$1";                  REGION_SOURCE="argument"
elif [[ -n "${AWS_REGION:-}" ]];     then REGION="${AWS_REGION}";       REGION_SOURCE="AWS_REGION"
elif [[ -n "${AWS_DEFAULT_REGION:-}" ]]; then REGION="${AWS_DEFAULT_REGION}"; REGION_SOURCE="AWS_DEFAULT_REGION"
elif r="$(platform_region)" && [[ -n "${r}" ]]; then REGION="${r}"; REGION_SOURCE="shared/env/platform.env"
elif r="$(aws configure get region 2>/dev/null)" && [[ -n "${r}" ]]; then REGION="${r}"; REGION_SOURCE="AWS CLI profile"
else REGION="eu-west-2";                                                 REGION_SOURCE="default (nothing configured)"
fi

FOUND=0
CHARGED=()   # items that cost money while they exist

hdr()  { printf '\n== %s ==\n' "$1"; }
ok()   { printf '  OK     %s\n' "$1"; }
bad()  { FOUND=1; printf '  FOUND  %s\n' "$1"; }
q()    { aws "$@" --region "${REGION}" --output text 2>/dev/null | sed '/^None$/d;/^$/d'; }

list() {   # list <label> <cost-note or ""> <output>
    local label="$1" cost="$2" out="$3"
    if [[ -z "${out}" ]]; then
        ok "no ${label}"
    else
        bad "${label}:"
        printf '%s\n' "${out}" | sed 's/^/           /'
        [[ -n "${cost}" ]] && CHARGED+=("${label} (${cost})")
    fi
}

echo "AWS RESOURCE CHECK  region=${REGION} (from ${REGION_SOURCE})  $(date '+%Y-%m-%d %H:%M:%S')"

if ! ACCOUNT="$(aws sts get-caller-identity --query Account --output text 2>/dev/null)"; then
    echo "[ERROR] Cannot reach AWS (credentials/network). Nothing checked."
    exit 2
fi
echo "Account: ${ACCOUNT}"

hdr "DESTROY IN PROGRESS?"
running="$(for pid in $(pgrep -x terraform 2>/dev/null); do ps -o pid=,command= -p "${pid}"; done)"
if [[ -n "${running}" ]]; then
    printf '  RUNNING  %s\n' "${running}" | head -3
    echo "  NOTE   results below may change -- run again when it finishes"
else
    ok "no destroy/terraform process running"
fi

hdr "KUBERNETES / COMPUTE"
list "EKS clusters"            "hourly"  "$(q eks list-clusters --query 'clusters[]')"
list "EC2 instances"           "hourly"  "$(q ec2 describe-instances --filters Name=instance-state-name,Values=pending,running,stopping,stopped --query 'Reservations[].Instances[].[InstanceId,State.Name,Tags[?Key==`Name`].Value|[0]]')"
list "Auto Scaling groups"     ""        "$(q autoscaling describe-auto-scaling-groups --query 'AutoScalingGroups[].AutoScalingGroupName')"

hdr "NETWORK"
list "non-default VPCs"        "blocks redeploy" "$(q ec2 describe-vpcs --filters Name=isDefault,Values=false --query 'Vpcs[].[VpcId,Tags[?Key==`Name`].Value|[0]]')"
list "NAT gateways"            "hourly"  "$(q ec2 describe-nat-gateways --filter Name=state,Values=pending,available --query 'NatGateways[].[NatGatewayId,VpcId,State]')"
list "Elastic IPs"             "hourly"  "$(q ec2 describe-addresses --query 'Addresses[].[PublicIp,AllocationId,AssociationId]')"
list "network interfaces (non-default VPCs)" "" "$(
    vpcs="$(q ec2 describe-vpcs --filters Name=isDefault,Values=false --query 'Vpcs[].VpcId' | tr '\t' ',')"
    [[ -n "${vpcs}" ]] && q ec2 describe-network-interfaces --filters "Name=vpc-id,Values=${vpcs}" --query 'NetworkInterfaces[].[NetworkInterfaceId,Status,Description]'
)"

hdr "LOAD BALANCERS"
list "ALB/NLB load balancers"  "hourly"  "$(q elbv2 describe-load-balancers --query 'LoadBalancers[].[LoadBalancerName,State.Code]')"
list "classic ELBs"            "hourly"  "$(q elb describe-load-balancers --query 'LoadBalancerDescriptions[].[LoadBalancerName,VPCId]')"
list "target groups"           ""        "$(q elbv2 describe-target-groups --query 'TargetGroups[].TargetGroupName')"

hdr "STORAGE"
list "unattached EBS volumes (any name)" "per GB-month" "$(q ec2 describe-volumes --filters Name=status,Values=available --query 'Volumes[].[VolumeId,Size,CreateTime]')"
list "EBS snapshots (owned)"   "per GB-month" "$(q ec2 describe-snapshots --owner-ids self --query 'Snapshots[].[SnapshotId,VolumeSize,StartTime]')"
list "ECR repositories"        "per GB-month" "$(q ecr describe-repositories --query 'repositories[].repositoryName')"
# 2026-10-08: one bucket per line, and Terraform state buckets are not backups.
_TF_STATE_BUCKETS="$(REPO_ROOT="${REPO}" bash "${REPO}/platform/cloud/aws/destroy/purge_leftovers.sh" --tf-buckets 2>/dev/null || true)"
[[ "${SKIP_GLOBAL:-0}" == "1" ]] || list "S3 backup buckets"       "per GB-month" "$(aws s3api list-buckets --query "Buckets[?contains(Name,'backup')].Name" --output text 2>/dev/null | tr '\t' '\n' | sed '/^None$/d;/^$/d' | _TF="${_TF_STATE_BUCKETS}" awk 'BEGIN{n=split(ENVIRON["_TF"],a,"\n"); for(i=1;i<=n;i++) k[a[i]]=1} !($0 in k)')"

hdr "IAM / LOGS (no hourly cost)"
[[ "${SKIP_GLOBAL:-0}" == "1" ]] || list "IAM roles (platform/eks)" "" "$(aws iam list-roles --query "Roles[?contains(RoleName,'platform') || contains(RoleName,'eks')].RoleName" --output text 2>/dev/null | sed '/^None$/d;/^$/d' | tr '\t' '\n')"
list "EKS log groups"          ""        "$(q logs describe-log-groups --log-group-name-prefix /aws/eks/ --query 'logGroups[].logGroupName')"

if [[ "${SKIP_GLOBAL:-0}" != "1" ]]; then
hdr "TERRAFORM STATE (what Terraform still believes exists)"
_sj="$(mktemp)"; bash "${REPO}/platform/lib/cloud_platform_access.sh" aws --state-json > "${_sj}" 2>/dev/null || true
[[ -f "${REPO}/platform/cloud/aws/eks/terraform/live/dev/backend_override.tf" ]] || : > "${_sj}"   # cloud state only when Terraform uses it
_lbl() { if [[ "$1" == "${_sj}" ]]; then echo "cloud state"; else echo "${1#${REPO}/}"; fi; }
states="$( { [[ -s "${_sj}" ]] && echo "${_sj}"; find "${REPO}/platform/cloud/aws" "${REPO}/infrastructure" -name terraform.tfstate -size +0 2>/dev/null; } || true)"
if [[ -z "${states}" ]]; then
    ok "no local AWS terraform.tfstate found"
else
    while IFS= read -r st; do
        res="$(python3 - "${st}" 2>/dev/null <<'PYSTATE'
import json, sys
d = json.load(open(sys.argv[1]))
for x in d.get("resources", []):
    if x.get("mode") == "managed":
        print(x["type"] + "." + x["name"])
PYSTATE
)"
        if [[ -z "${res}" ]]; then
            ok "empty: $(_lbl "${st}")"
        else
            printf '  STATE  %s still lists %s resource(s):\n' "$(_lbl "${st}")" "$(printf '%s\n' "${res}" | wc -l | tr -d ' ')"
            printf '%s\n' "${res}" | head -15 | sed 's/^/           /'
            echo "         (compare with the AWS sections above: if AWS shows nothing, the state is"
            echo "          just stale and costs nothing; if AWS still shows them, the destroy did not finish)"
        fi
    done <<< "${states}"
fi
fi

echo
echo "================================================================"
if [[ "${FOUND}" == "0" ]]; then
    echo "RESULT: AWS CLEAN -- nothing found in ${REGION}"
    exit 0
fi
if [[ "${DESTROY_GATE:-0}" == "1" ]]; then
    # After a destroy: fail only on billable-by-the-hour items, EKS, or the VPC.
    blocking=()
    for c in "${CHARGED[@]+"${CHARGED[@]}"}"; do
        # 2026-10-08: stored data bills too (disks, snapshots, images, backups),
        # so it now fails the destroy. Only kept on purpose with KEEP_BACKUPS=1
        # (S3 backups) or KEEP_IMAGES=1 (ECR).
        if [[ "${c}" == "S3 backup buckets"* && "${KEEP_BACKUPS:-0}" == "1" ]]; then continue; fi
        if [[ "${c}" == "ECR repositories"* && "${KEEP_IMAGES:-0}" == "1" ]]; then continue; fi
        [[ "${c}" == *hourly* || "${c}" == *"blocks redeploy"* || "${c}" == *"per GB-month"* ]] && blocking+=("${c}")
    done
    if [[ "${#blocking[@]}" -eq 0 ]]; then
        echo "RESULT: DESTROY VERIFIED -- nothing billable left in ${REGION}"
        echo "        (items listed above are non-billable or retained storage -- review if unexpected)"
        exit 0
    fi
    echo "RESULT: DESTROY INCOMPLETE in ${REGION}"
    printf '  - %s\n' "${blocking[@]}"
    exit 1
fi
echo "RESULT: RESOURCES STILL EXIST in ${REGION}"
if [[ "${#CHARGED[@]}" -gt 0 ]]; then
    echo "Costing money / blocking:"
    printf '  - %s\n' "${CHARGED[@]}"
fi
exit 1
