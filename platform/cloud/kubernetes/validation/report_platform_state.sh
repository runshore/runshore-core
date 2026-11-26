#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"

REPORT_DIR="${RUNTIME_ROOT}/reports"
INVENTORY_DIR="${RUNTIME_ROOT}/inventory"
TF_DIR="${CLOUD_ROOT}/terraform/live/dev/k8s"

mkdir -p "${REPORT_DIR}"

REPORT_FILE="${REPORT_DIR}/platform_state_report.txt"

exec > >(tee "${REPORT_FILE}") 2>&1

echo "=================================================="
echo " PLATFORM STATE REPORT"
echo "=================================================="
echo

date
echo

echo "=================================================="
echo " TERRAFORM OUTPUTS"
echo "=================================================="
echo

if [[ -d "${TF_DIR}" ]]; then
    cd "${TF_DIR}"
    terraform output || true
    echo
    echo "=================================================="
    echo " TERRAFORM RESOURCES"
    echo "=================================================="
    echo
    terraform state list || true
    cd "${ROOT_DIR}"
else
    echo "[WARN] Terraform directory missing: ${TF_DIR}"
fi

echo
echo "=================================================="
echo " EC2 INSTANCES"
echo "=================================================="
echo

aws ec2 describe-instances \
--region "${AWS_REGION}" \
--query 'Reservations[*].Instances[*].[Tags[?Key==`Name`].Value|[0],InstanceId,InstanceType,State.Name,PublicIpAddress]' \
--output table || true

echo
echo "=================================================="
echo " VPC"
echo "=================================================="
echo

aws ec2 describe-vpcs \
--region "${AWS_REGION}" \
--query 'Vpcs[*].[VpcId,CidrBlock,State]' \
--output table || true

echo
echo "=================================================="
echo " SECURITY GROUPS"
echo "=================================================="
echo

aws ec2 describe-security-groups \
--region "${AWS_REGION}" \
--query 'SecurityGroups[*].[GroupName,GroupId]' \
--output table || true

echo
echo "=================================================="
echo " RUNTIME INVENTORY"
echo "=================================================="
echo

if [[ -f "${INVENTORY_DIR}/runtime.env" ]]; then

    cat "${INVENTORY_DIR}/runtime.env"

    source "${INVENTORY_DIR}/runtime.env"

else

    echo "[WARN] runtime inventory missing"

fi

echo
echo "=================================================="
echo " SSH CONNECTIVITY"
echo "=================================================="
echo

if [[ -f "${INVENTORY_DIR}/runtime.env" ]]; then

    for HOST in ${WORKER_IPS}
    do

        echo "[INFO] Testing worker SSH: ${HOST}"

        if ssh \
            -o StrictHostKeyChecking=no \
            -o ConnectTimeout=5 \
            -i "${SSH_KEY_PATH}" \
            "${DEFAULT_REMOTE_USER}@${HOST}" \
            "hostname" >/dev/null 2>&1
        then
            echo "[OK] SSH reachable: ${HOST}"
        else
            echo "[WARN] SSH failed: ${HOST}"
        fi

    done

    echo
    echo "[INFO] Testing control plane SSH: ${CONTROL_PLANE_IP}"

    if ssh \
        -o StrictHostKeyChecking=no \
        -o ConnectTimeout=5 \
        -i "${SSH_KEY_PATH}" \
        "${DEFAULT_REMOTE_USER}@${CONTROL_PLANE_IP}" \
        "hostname" >/dev/null 2>&1
    then
        echo "[OK] SSH reachable: ${CONTROL_PLANE_IP}"
    else
        echo "[WARN] SSH failed: ${CONTROL_PLANE_IP}"
    fi

fi

echo
echo "=================================================="
echo " KUBERNETES"
echo "=================================================="
echo

if command -v kubectl >/dev/null 2>&1; then

    kubectl get nodes -o wide || true

    echo

    kubectl get pods -A || true

    echo

    kubectl top nodes || true

else

    echo "[WARN] kubectl not installed"

fi

echo
echo "=================================================="
echo " PLATFORM REPORT COMPLETE"
echo "=================================================="
echo

echo "[INFO] Report written to:"
echo "${REPORT_FILE}"
