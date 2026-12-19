#!/usr/bin/env bash
###############################################################################
# platform/cloud/aws/destroy/finalize_destroy.sh <previous-exit-code>
#
# Runs automatically at the end of the AWS destroy orchestrator.
#   1. If Terraform still holds the VPC (a destroy blocked by resources
#      Kubernetes created outside Terraform), remove ONLY those Kubernetes-
#      created blockers inside that VPC, then re-run terraform destroy so
#      Terraform remains the owner of its state.
#   2. (The EKS orphan post-sweep is run by the orchestrator itself.)
#   3. Gate: run the full AWS check. Exit 1 if anything billable, an EKS
#      cluster, or the platform VPC remains -- the destroy then shows FAILED.
###############################################################################
set -uo pipefail

PREV_RC="${1:-0}"
ROOT_DIR="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)}"
TF_DIR="${AWS_EKS_TF_DIR:-${ROOT_DIR}/platform/cloud/aws/eks/terraform/live/dev}"
STATE="${TF_DIR}/terraform.tfstate"
CHECK="${ROOT_DIR}/platform/cloud/aws/validation/check_clean.sh"

platform_region() {
    sed -nE 's/^[[:space:]]*(export[[:space:]]+)?AWS_(DEFAULT_)?REGION=["'"'"']?(\$\{AWS_(DEFAULT_)?REGION:-)?([a-z0-9-]+).*/\5/p' \
        "${ROOT_DIR}/shared/env/platform.env" 2>/dev/null | head -1
}
REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-$(platform_region)}}"
REGION="${REGION:-$(aws configure get region 2>/dev/null)}"
REGION="${REGION:-eu-west-2}"
export AWS_REGION="${REGION}"

q() { aws "$@" --region "${REGION}" --output text 2>/dev/null | sed '/^None$/d;/^$/d'; }

echo
echo "=================================================="
echo " FINALIZE AWS DESTROY (region ${REGION})"
echo "=================================================="
[[ "${PREV_RC}" == "0" ]] || echo "[WARN] Destroy steps exited ${PREV_RC} -- attempting to finish the teardown"

state_vpc_id() {
    local _sj; _sj="$(mktemp)"   # cloud state when used, else the local file
    bash "${ROOT_DIR}/platform/lib/cloud_platform_access.sh" aws --state-json > "${_sj}" 2>/dev/null
    [[ -s "${_sj}" ]] || { rm -f "${_sj}"; return 0; }
    python3 - "${_sj}" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for r in d.get("resources", []):
    if r.get("mode") == "managed" and r.get("type") == "aws_vpc":
        for i in r.get("instances", []):
            print(i.get("attributes", {}).get("id", ""))
PY
    rm -f "${_sj}"
}

clusters="$(q eks list-clusters --query 'clusters[]')"
if [[ -n "${clusters}" ]]; then
    echo "[WARN] EKS cluster(s) still exist (${clusters}) -- not touching the VPC"
else
    VPC_ID="$(state_vpc_id | head -1)"
    if [[ -n "${VPC_ID}" && -n "$(q ec2 describe-vpcs --vpc-ids "${VPC_ID}" --query 'Vpcs[].VpcId')" ]]; then
        echo "[INFO] Terraform still holds VPC ${VPC_ID} -- clearing Kubernetes-created blockers"

        for lb in $(q elb describe-load-balancers --query "LoadBalancerDescriptions[?VPCId=='${VPC_ID}'].LoadBalancerName"); do
            echo "  delete classic ELB ${lb}"
            aws elb delete-load-balancer --region "${REGION}" --load-balancer-name "${lb}" || true
        done
        [[ -n "${lb:-}" ]] && sleep 20   # ELB network interfaces take a moment to release

        for eni in $(q ec2 describe-network-interfaces --filters "Name=vpc-id,Values=${VPC_ID}" Name=status,Values=available --query 'NetworkInterfaces[].NetworkInterfaceId'); do
            echo "  delete network interface ${eni}"
            aws ec2 delete-network-interface --region "${REGION}" --network-interface-id "${eni}" || true
        done

        # Only security groups Kubernetes created (k8s-* names or kubernetes.io tags).
        for sg in $(q ec2 describe-security-groups --filters "Name=vpc-id,Values=${VPC_ID}" \
            --query "SecurityGroups[?GroupName!='default' && (starts_with(GroupName,'k8s-') || Tags[?starts_with(Key,'kubernetes.io/')])].GroupId"); do
            echo "  delete Kubernetes security group ${sg}"
            aws ec2 delete-security-group --region "${REGION}" --group-id "${sg}" || true
        done

        # Only real terraform processes (not shells that merely mention the word).
        other_tf="$(for pid in $(pgrep -x terraform 2>/dev/null); do ps -o pid=,command= -p "${pid}"; done)"
        if [[ -n "${other_tf}" ]]; then
            echo "[WARN] Another Terraform run holds the state lock:"
            printf '%s\n' "${other_tf}" | sed 's/^/         /'
            echo "       Finish it (answer its prompt) or cancel it (Ctrl+C), then press DESTROY again."
        else
            echo "[INFO] Re-running terraform destroy in ${TF_DIR#${ROOT_DIR}/}"
            [[ -d "${TF_DIR}/.terraform" ]] || terraform -chdir="${TF_DIR}" init -input=false -no-color >/dev/null
            if terraform -chdir="${TF_DIR}" destroy -auto-approve -input=false -no-color -lock-timeout=60s; then
                echo "[OK] Terraform destroy completed"
            else
                echo "[ERROR] terraform destroy still failing -- see output above"
            fi
        fi
    else
        echo "[OK] Terraform holds no VPC that still exists"
    fi

fi

# 2026-10-08: remove everything else that still bills, then the check below proves it.
bash "${ROOT_DIR}/platform/cloud/aws/destroy/purge_leftovers.sh" "${REGION}" || true

echo
echo "[INFO] Verifying nothing billable remains"
if [[ ! -f "${CHECK}" ]]; then
    echo "[ERROR] Check script missing: ${CHECK}"
    exit 1
fi
DESTROY_GATE=1 REPO_ROOT="${ROOT_DIR}" bash "${CHECK}" "${REGION}"
