#!/usr/bin/env bash
###############################################################################
# platform/cloud/aws/destroy/purge_leftovers.sh [REGION]
# Called by finalize_destroy.sh after the EKS/Terraform teardown and BEFORE
# the final gate (validation/check_clean.sh). Removes everything left in the
# platform region that keeps billing, whatever its name:
#   EC2 instances (incl. the dbplat-demo host), load balancers, NAT gateways,
#   unassociated Elastic IPs, unattached EBS volumes, owned EBS snapshots,
#   ECR repositories, and S3 buckets with "backup" in the name.
# Never removed: anything tagged keep=true, the EC2 instance this runs on,
# Terraform state buckets (backend "s3"). KEEP_BACKUPS=1 keeps S3 backups,
# KEEP_IMAGES=1 keeps ECR. Does nothing while an EKS cluster still exists
# (the gate then fails and reports it).
###############################################################################
set -uo pipefail
ROOT_DIR="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)}"
# Terraform state buckets (backend "s3") are never touched. --tf-buckets prints
# them (the final check uses this so it does not count them as backups).
TF_BUCKETS="$(python3 - "${ROOT_DIR}/platform" <<'PYB'
import json, os, re, sys
out = set()
for root, dirs, files in os.walk(sys.argv[1]):
    for f in files:
        p = os.path.join(root, f)
        if f == "terraform.tfstate" and os.path.basename(root) == ".terraform":
            try:
                be = json.load(open(p)).get("backend") or {}
                if be.get("type") == "s3" and (be.get("config") or {}).get("bucket"):
                    out.add(be["config"]["bucket"])
            except Exception:
                pass
        elif f.endswith(".tf") and "/.terraform" not in root:
            try:
                for blk in re.findall(r'backend\s+"s3"\s*\{([^}]*)\}', open(p, errors="ignore").read()):
                    out.update(re.findall(r'bucket\s*=\s*"([^"$]+)"', blk))
            except Exception:
                pass
print("\n".join(sorted(out)))
PYB
)"
if [[ "${1:-}" == "--tf-buckets" ]]; then printf '%s\n' "${TF_BUCKETS}" | sed '/^$/d'; exit 0; fi
REGION="${1:-${AWS_REGION:-${AWS_DEFAULT_REGION:-eu-west-2}}}"
export AWS_PAGER=""
ERRF="$(mktemp)"; trap 'rm -f "${ERRF}"' EXIT
FAILED=0
q() { aws "$@" --region "${REGION}" --output text 2>/dev/null | tr '\t' '\n' | sed '/^None$/d;/^$/d'; }
run() {  # run DESCRIPTION aws-args...
    local d="$1"; shift
    if aws "$@" >/dev/null 2>"${ERRF}"; then echo "  [OK] ${d}"
    elif grep -qiE 'NotFound|does not exist|NoSuchBucket|InvalidAllocationID' "${ERRF}"; then echo "  [OK] ${d} (already gone)"
    else echo "  [FAIL] ${d}: $(grep -v '^$' "${ERRF}" | head -1)"; FAILED=1; fi
}
NOKEEP="!(Tags[?Key=='keep' && Value=='true'])"

echo
echo "=================================================="
echo " REMOVE EVERYTHING LEFT THAT BILLS (region ${REGION})"
echo "=================================================="
if [[ -n "$(q eks list-clusters --query 'clusters[]')" ]]; then
    echo "[SKIP] an EKS cluster still exists -- not removing anything (the check below will report it)"
    exit 0
fi

# The instance this runs on (destroying FROM the AWS demo host must not kill it).
SELF=""
tok="$(curl -s --max-time 1 -X PUT -H 'X-aws-ec2-metadata-token-ttl-seconds: 60' http://169.254.169.254/latest/api/token 2>/dev/null || true)"
[[ -n "${tok}" ]] && SELF="$(curl -s --max-time 1 -H "X-aws-ec2-metadata-token: ${tok}" http://169.254.169.254/latest/meta-data/instance-id 2>/dev/null || true)"
[[ "${SELF}" =~ ^i-[0-9a-f]+$ ]] || SELF=""
[[ -n "${SELF}" ]] && echo "  [INFO] running on ${SELF} -- it will be kept"

ids="$(q ec2 describe-instances --filters Name=instance-state-name,Values=pending,running,stopping,stopped \
        --query "Reservations[].Instances[?${NOKEEP}].InstanceId" | grep -vxF "${SELF:-//}" || true)"
if [[ -n "${ids}" ]]; then
    # shellcheck disable=SC2086
    run "terminate EC2 instance(s) $(echo ${ids})" ec2 terminate-instances --region "${REGION}" --instance-ids ${ids}
    echo "  [INFO] waiting for them to terminate (their disks go with them)"
    # shellcheck disable=SC2086
    aws ec2 wait instance-terminated --region "${REGION}" --instance-ids ${ids} 2>/dev/null || echo "  [WARN] still terminating -- the check below re-reads AWS"
fi

for arn in $(q elbv2 describe-load-balancers --query 'LoadBalancers[].LoadBalancerArn'); do
    run "delete load balancer ${arn##*/}" elbv2 delete-load-balancer --region "${REGION}" --load-balancer-arn "${arn}"
done
for lb in $(q elb describe-load-balancers --query 'LoadBalancerDescriptions[].LoadBalancerName'); do
    run "delete classic load balancer ${lb}" elb delete-load-balancer --region "${REGION}" --load-balancer-name "${lb}"
done
nats="$(q ec2 describe-nat-gateways --filter Name=state,Values=pending,available --query "NatGateways[?${NOKEEP}].NatGatewayId")"
for n in ${nats}; do run "delete NAT gateway ${n}" ec2 delete-nat-gateway --region "${REGION}" --nat-gateway-id "${n}"; done
# shellcheck disable=SC2086
[[ -n "${nats}" ]] && { aws ec2 wait nat-gateway-deleted --region "${REGION}" --nat-gateway-ids ${nats} 2>/dev/null || true; }
for a in $(q ec2 describe-addresses --query "Addresses[?AssociationId==null && ${NOKEEP}].AllocationId"); do
    run "release Elastic IP ${a}" ec2 release-address --region "${REGION}" --allocation-id "${a}"
done
for v in $(q ec2 describe-volumes --filters Name=status,Values=available --query "Volumes[?${NOKEEP}].VolumeId"); do
    run "delete EBS volume ${v}" ec2 delete-volume --region "${REGION}" --volume-id "${v}"
done
for s in $(q ec2 describe-snapshots --owner-ids self --query "Snapshots[?${NOKEEP}].SnapshotId"); do
    run "delete EBS snapshot ${s}" ec2 delete-snapshot --region "${REGION}" --snapshot-id "${s}"
done
if [[ "${KEEP_IMAGES:-0}" == "1" ]]; then echo "  [KEEP] ECR repositories (KEEP_IMAGES=1)"
else
    for r in $(q ecr describe-repositories --query 'repositories[].repositoryName'); do
        run "delete ECR repository ${r}" ecr delete-repository --region "${REGION}" --repository-name "${r}" --force
    done
fi

empty_bucket() {  # every object version and delete marker, then the bucket
    local b="$1" js del
    aws s3 rm "s3://${b}" --recursive >/dev/null 2>&1 || true
    while js="$(aws s3api list-object-versions --bucket "${b}" --max-items 1000 --output json 2>/dev/null)"; do
        del="$(python3 -c 'import json,sys
d = json.load(sys.stdin) or {}
o = [{"Key": x["Key"], "VersionId": x["VersionId"]} for x in (d.get("Versions") or []) + (d.get("DeleteMarkers") or [])]
print(json.dumps({"Objects": o, "Quiet": True}) if o else "")' <<<"${js}")"
        [[ -n "${del}" ]] || break
        aws s3api delete-objects --bucket "${b}" --delete "${del}" >/dev/null 2>&1 || break
    done
    run "delete S3 bucket ${b}" s3api delete-bucket --bucket "${b}"
}
# S3 backup buckets (S3 is global).
if [[ "${KEEP_BACKUPS:-0}" == "1" ]]; then echo "  [KEEP] S3 backup buckets (KEEP_BACKUPS=1)"
else
    for b in $(aws s3api list-buckets --query "Buckets[?contains(Name,'backup')].Name" --output text 2>/dev/null | tr '\t' '\n' | sed '/^None$/d;/^$/d'); do
        if grep -qxF "${b}" <<<"${TF_BUCKETS}"; then echo "  [KEEP] ${b} (Terraform state)"; continue; fi
        if aws s3api get-bucket-tagging --bucket "${b}" --query "TagSet[?Key=='keep'].Value" --output text 2>/dev/null | grep -qx true; then
            echo "  [KEEP] ${b} (keep=true)"; continue
        fi
        empty_bucket "${b}"
    done
fi
[[ ${FAILED} -eq 0 ]] && echo "[OK] removal pass done -- the check below proves the result" || echo "[WARN] some removals failed -- the check below will list what is left"
exit 0
