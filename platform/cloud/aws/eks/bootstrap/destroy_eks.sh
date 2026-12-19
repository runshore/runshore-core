#!/usr/bin/env bash

set -Eeuo pipefail

BASE_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../" && pwd
)"

source "${BASE_DIR}/shared/env/eks.env"

TF_DIR="${BASE_DIR}/${EKS_TERRAFORM_DIR}"

LOG_DIR="${BASE_DIR}/platform/cloud/aws/eks/runtime/logs"
mkdir -p "${LOG_DIR}"

LOG_FILE="${LOG_DIR}/destroy_eks_$(date +%Y%m%d_%H%M%S).log"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo
echo "=================================================="
echo " DESTROY EKS"
echo "=================================================="

# Terraform destroy; recover when AWS refuses (e.g. a node group stuck in
# DELETE_FAILED / DEGRADED): delete the node groups directly, wait, retry.
# Same contract as GCP destroy_gke.sh and Azure destroy_aks.sh.
# Waits are ${CLOUD_DESTROY_WAIT:-60}s.
eks_destroy_with_recovery() {
    local i ng st
    _try_show() { local ok="$1" bad="$2" out; shift 2
        if out="$("$@" 2>&1)"; then echo "${ok}"; else echo "${bad}: $(printf '%s\n' "${out}" | grep -v '^[[:space:]]*$' | tail -1)"; fi; }
    for i in 1 2 3; do
        terraform destroy -auto-approve -input=false && return 0
        echo "[WARN] terraform destroy failed (try ${i}/3)"
        (( i < 3 )) || break
        echo "[STEP 1b] Recover: delete the EKS node groups directly, then retry"
        for ng in $(aws eks list-nodegroups --region "${AWS_REGION}" --cluster-name "${EKS_CLUSTER_NAME}" \
                      --query 'nodegroups[]' --output text 2>/dev/null); do
            [[ "${ng}" == "None" ]] && continue
            st="$(aws eks describe-nodegroup --region "${AWS_REGION}" --cluster-name "${EKS_CLUSTER_NAME}" \
                    --nodegroup-name "${ng}" --query 'nodegroup.status' --output text 2>/dev/null || true)"
            echo "[INFO] node group ${ng}: ${st:-unknown}"
            [[ "${st}" == "DELETING" ]] || _try_show "[OK] node group ${ng}: delete started" "[WARN] node group ${ng}: delete refused" \
                aws eks delete-nodegroup --region "${AWS_REGION}" --cluster-name "${EKS_CLUSTER_NAME}" --nodegroup-name "${ng}"
            _try_show "[OK] node group ${ng} deleted" "[WARN] node group ${ng} still present" \
                aws eks wait nodegroup-deleted --region "${AWS_REGION}" --cluster-name "${EKS_CLUSTER_NAME}" --nodegroup-name "${ng}"
        done
        sleep "${CLOUD_DESTROY_WAIT:-60}"
    done
    echo "[ERROR] AWS still refuses to destroy the EKS platform -- terraform's reason is above."
    echo "        Check https://health.aws.amazon.com for an outage in ${AWS_REGION}. Press DESTROY again in 15-30 min."
    return 1
}

echo
echo "[STEP 1] Terraform Destroy"

cd "${TF_DIR}"

eks_destroy_with_recovery

echo
echo "[STEP 2] Validate Cluster Removal"

if aws eks describe-cluster \
  --region "${AWS_REGION}" \
  --name "${EKS_CLUSTER_NAME}" \
  >/dev/null 2>&1
then
  echo "[ERROR] Cluster still exists"
  exit 1
else
  echo "[INFO] Cluster successfully removed"
fi

echo
echo "[STEP 3] Clean up any orphaned IAM roles"
echo
echo "[INFO] Confirmed live: Terraform destroy only removes IAM roles it"
echo "[INFO] currently tracks in its own state. A role created under a"
echo "[INFO] naming scheme this state no longer references (e.g. after"
echo "[INFO] a cluster-name change) becomes permanently invisible to"
echo "[INFO] terraform destroy, even though it's the same real AWS"
echo "[INFO] resource conceptually. Safety net: check for this run's"
echo "[INFO] own role names directly via the AWS API, not Terraform"
echo "[INFO] state, and clean them up if they're still there."

cleanup_orphaned_role() {
  local ROLE_NAME="$1"

  if ! aws iam get-role --role-name "${ROLE_NAME}" >/dev/null 2>&1; then
    echo "[OK] ${ROLE_NAME}: already gone"
    return 0
  fi

  echo "[WARN] ${ROLE_NAME}: still exists after terraform destroy -- cleaning up"

  local POLICY_ARNS
  POLICY_ARNS="$(
    aws iam list-attached-role-policies \
      --role-name "${ROLE_NAME}" \
      --query 'AttachedPolicies[].PolicyArn' \
      --output text
  )"

  for POLICY_ARN in ${POLICY_ARNS}; do
    echo "[INFO] Detaching ${POLICY_ARN} from ${ROLE_NAME}"
    aws iam detach-role-policy \
      --role-name "${ROLE_NAME}" \
      --policy-arn "${POLICY_ARN}"
  done

  aws iam delete-role --role-name "${ROLE_NAME}"
  echo "[OK] ${ROLE_NAME}: removed"
}

cleanup_orphaned_role "${EKS_CLUSTER_NAME}-cluster-role"
cleanup_orphaned_role "${EKS_CLUSTER_NAME}-node-role"

echo
echo "=================================================="
echo " EKS DESTROY COMPLETE"
echo "=================================================="
