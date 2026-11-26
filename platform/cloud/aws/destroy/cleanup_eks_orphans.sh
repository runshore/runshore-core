#!/usr/bin/env bash
###############################################################################
# platform/cloud/aws/destroy/cleanup_eks_orphans.sh
#
# Removes AWS resources that Kubernetes creates on behalf of an EKS cluster and
# that deleting the cluster does NOT remove (they keep billing):
#   - Load balancers from Service type=LoadBalancer (classic ELB, ALB, NLB)
#   - EBS volumes from PersistentVolumeClaims
#
# Resources are found by the cluster tag Kubernetes applies, never by name:
#   kubernetes.io/cluster/<cluster>   (legacy cloud provider / ELB / volumes)
#   elbv2.k8s.aws/cluster=<cluster>   (AWS Load Balancer Controller)
#   KubernetesCluster=<cluster>       (EBS CSI driver volumes)
#
# Phases:
#   pre   (cluster still exists)  delete LoadBalancer Services and PVCs so the
#                                  controllers release their AWS resources
#   post  (after cluster deletion) sweep AWS for anything still tagged
#   report                         list tagged resources only (use for SHUTDOWN)
#
# SAFE BY DEFAULT: without --apply nothing is deleted (dry run).
#
# Usage:
#   cleanup_eks_orphans.sh --cluster NAME --region REGION --phase pre|post|report [--apply]
###############################################################################

set -uo pipefail

CLUSTER=""
REGION="${AWS_REGION:-eu-west-2}"
PHASE="report"
APPLY="false"
export AWS_PAGER=""

while [ $# -gt 0 ]; do
    case "$1" in
        --cluster) CLUSTER="${2:-}"; shift 2 ;;
        --region)  REGION="${2:-}";  shift 2 ;;
        --phase)   PHASE="${2:-}";   shift 2 ;;
        --apply)   APPLY="true";     shift ;;
        *) echo "[FAIL] Unknown argument: $1"; exit 2 ;;
    esac
done

[ -n "${CLUSTER}" ] || { echo "[FAIL] --cluster is required"; exit 2; }
case "${PHASE}" in pre|post|report) ;; *) echo "[FAIL] --phase must be pre, post or report"; exit 2 ;; esac
command -v aws >/dev/null 2>&1 || { echo "[FAIL] aws CLI not found"; exit 2; }

MODE="DRY RUN"; [ "${APPLY}" = "true" ] && MODE="APPLY"
FOUND=0
FAILED=0

echo "=================================================================="
echo " EKS ORPHAN CLEANUP  phase=${PHASE}  cluster=${CLUSTER}  region=${REGION}  mode=${MODE}"
echo "=================================================================="

act() {
    # act "<description>" <command...>
    local desc="$1"; shift
    FOUND=$((FOUND + 1))
    if [ "${APPLY}" != "true" ]; then
        echo "[DRY RUN] would ${desc}"
        return 0
    fi
    if "$@" >/dev/null 2>&1; then
        echo "[PASS] ${desc}"
    else
        echo "[FAIL] ${desc}"
        FAILED=$((FAILED + 1))
    fi
}

###############################################################################
# PRE: release AWS resources through Kubernetes while the cluster still exists
###############################################################################
phase_pre() {
    command -v kubectl >/dev/null 2>&1 || { echo "[WARN] kubectl not found; skipping pre phase"; return 0; }
    if ! kubectl get ns >/dev/null 2>&1; then
        echo "[WARN] cluster not reachable via kubectl; skipping pre phase (post sweep still covers AWS)"
        return 0
    fi

    echo
    echo "--- LoadBalancer Services ---"
    # Process substitution (not a pipe) so FOUND/FAILED are counted in this shell.
    while read -r ns name; do
        [ -n "${name:-}" ] || continue
        act "delete Service ${ns}/${name} (type LoadBalancer)" kubectl delete svc -n "${ns}" "${name}" --wait=true --timeout=180s
    done < <(kubectl get svc -A -o jsonpath='{range .items[?(@.spec.type=="LoadBalancer")]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' 2>/dev/null)

    echo
    echo "--- PersistentVolumeClaims ---"
    while read -r ns name; do
        [ -n "${name:-}" ] || continue
        act "delete PVC ${ns}/${name}" kubectl delete pvc -n "${ns}" "${name}" --wait=false
    done < <(kubectl get pvc -A -o jsonpath='{range .items[*]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' 2>/dev/null)

    # Only wait when something was actually released (safe to call repeatedly).
    if [ "${APPLY}" = "true" ] && [ "${FOUND}" -gt 0 ]; then
        echo "[INFO] waiting up to 120s for AWS to release load balancers and volumes..."
        sleep 120
    fi
}

###############################################################################
# AWS sweeps (post / report)
###############################################################################
tagged_classic_elbs() {
    local names batch n
    names=$(aws elb describe-load-balancers --region "${REGION}" \
        --query 'LoadBalancerDescriptions[].LoadBalancerName' --output text 2>/dev/null | tr '\t' '\n' | grep -v '^$' || true)
    [ -n "${names}" ] || return 0
    # describe-tags accepts up to 20 names per call
    echo "${names}" | xargs -n 20 | while read -r batch; do
        # shellcheck disable=SC2086
        aws elb describe-tags --region "${REGION}" --load-balancer-names ${batch} \
            --query "TagDescriptions[?Tags[?Key=='kubernetes.io/cluster/${CLUSTER}']].LoadBalancerName" \
            --output text 2>/dev/null | tr '\t' '\n' | grep -v '^$' || true
    done
}

tagged_elbv2() {
    local arns batch
    arns=$(aws elbv2 describe-load-balancers --region "${REGION}" \
        --query 'LoadBalancers[].LoadBalancerArn' --output text 2>/dev/null | tr '\t' '\n' | grep -v '^$' || true)
    [ -n "${arns}" ] || return 0
    echo "${arns}" | xargs -n 20 | while read -r batch; do
        # shellcheck disable=SC2086
        aws elbv2 describe-tags --region "${REGION}" --resource-arns ${batch} \
            --query "TagDescriptions[?Tags[?Key=='kubernetes.io/cluster/${CLUSTER}' || (Key=='elbv2.k8s.aws/cluster' && Value=='${CLUSTER}')]].ResourceArn" \
            --output text 2>/dev/null | tr '\t' '\n' | grep -v '^$' || true
    done
}

# Namespaces the platform creates PVCs in.
PLATFORM_NAMESPACES="pmm,mysql,postgres,mongodb,sybase,newrelic,splunk"

# Fallback for EBS CSI volumes created WITHOUT a cluster-name tag (driver
# installed without controller.k8sTagClusterId): they only carry
# ebs.csi.aws.com/cluster=true. Matched ONLY when no EKS cluster exists in the
# region at all -- then nothing can be using them. If AWS cannot be queried,
# the fallback is skipped (never guessed).
untagged_platform_csi_volumes() {
    local clusters
    clusters="$(aws eks list-clusters --region "${REGION}" --query 'clusters' --output text 2>/dev/null)" || return 0
    if [ -n "$(printf '%s' "${clusters}" | tr -d '[:space:]')" ]; then
        return 0
    fi
    aws ec2 describe-volumes --region "${REGION}" \
        --filters Name=status,Values=available \
                  Name=tag:ebs.csi.aws.com/cluster,Values=true \
                  "Name=tag:kubernetes.io/created-for/pvc/namespace,Values=${PLATFORM_NAMESPACES}" \
        --query 'Volumes[].VolumeId' --output text 2>/dev/null
}

tagged_available_volumes() {
    {
        aws ec2 describe-volumes --region "${REGION}" \
            --filters Name=status,Values=available "Name=tag-key,Values=kubernetes.io/cluster/${CLUSTER}" \
            --query 'Volumes[].VolumeId' --output text 2>/dev/null
        aws ec2 describe-volumes --region "${REGION}" \
            --filters Name=status,Values=available "Name=tag:KubernetesCluster,Values=${CLUSTER}" \
            --query 'Volumes[].VolumeId' --output text 2>/dev/null
        untagged_platform_csi_volumes
    } | tr '\t' '\n' | grep -v '^$' | sort -u || true
}

aws_sweep() {
    echo
    echo "--- Classic load balancers tagged for ${CLUSTER} ---"
    for lb in $(tagged_classic_elbs); do
        act "delete classic ELB ${lb}" aws elb delete-load-balancer --region "${REGION}" --load-balancer-name "${lb}"
    done

    echo
    echo "--- ALB/NLB tagged for ${CLUSTER} ---"
    for arn in $(tagged_elbv2); do
        act "delete load balancer ${arn##*/}" aws elbv2 delete-load-balancer --region "${REGION}" --load-balancer-arn "${arn}"
    done

    echo
    echo "--- Unattached EBS volumes for ${CLUSTER} (cluster-tagged, or platform CSI volumes when no EKS cluster exists) ---"
    for vol in $(tagged_available_volumes); do
        act "delete EBS volume ${vol}" aws ec2 delete-volume --region "${REGION}" --volume-id "${vol}"
    done
}

report_only() {
    APPLY="false"
    echo
    echo "[INFO] REPORT mode: resources below keep billing while the environment is shut down."
    aws_sweep
}

case "${PHASE}" in
    pre)    phase_pre ;;
    post)   aws_sweep ;;
    report) report_only ;;
esac

echo
echo "=================================================================="
if [ "${FOUND}" -eq 0 ]; then
    echo " RESULT: nothing tagged for ${CLUSTER} found"
elif [ "${APPLY}" != "true" ]; then
    echo " RESULT: ${FOUND} resource(s) found (dry run, nothing deleted; re-run with --apply)"
elif [ "${FAILED}" -eq 0 ]; then
    echo " RESULT: ${FOUND} resource(s) removed"
else
    echo " RESULT: ${FAILED} of ${FOUND} removal(s) FAILED - see [FAIL] lines"
fi
echo "=================================================================="
[ "${FAILED}" -eq 0 ]
