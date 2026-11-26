#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"

INVENTORY_DIR="${RUNTIME_ROOT}/inventory"
TERRAFORM_DIR="${CLOUD_ROOT}/terraform/live/dev"

RUNTIME_FILE="${INVENTORY_DIR}/runtime.env"
HOSTS_FILE="${INVENTORY_DIR}/hosts.ini"

mkdir -p "${INVENTORY_DIR}"

echo "=================================================="
echo "GENERATE RUNTIME INVENTORY"
echo "=================================================="

CONTROL_IP="$(
terraform -chdir="${TERRAFORM_DIR}" output -raw control_plane_ip
)"

WORKER_IPS="$(
terraform -chdir="${TERRAFORM_DIR}" output -json worker_ips | jq -r '.[]'
)"

cat > "${RUNTIME_FILE}" <<RUNTIME
CONTROL_PLANE_IP=${CONTROL_IP}
WORKER_IPS="$(echo "${WORKER_IPS}" | xargs)"
RUNTIME

cat > "${HOSTS_FILE}" <<INVENTORY
[k8s_control_plane]
control-plane ansible_host=${CONTROL_IP}

[k8s_workers]
INVENTORY

COUNT=1

for worker_ip in ${WORKER_IPS}
do
    echo "worker-${COUNT} ansible_host=${worker_ip}" >> "${HOSTS_FILE}"
    COUNT=$((COUNT + 1))
done

cat >> "${HOSTS_FILE}" <<'INVENTORY'

[k8s_cluster:children]
k8s_control_plane
k8s_workers

[k8s_cluster:vars]
ansible_user=ubuntu
INVENTORY

echo
echo "[OK] Runtime inventory generated"

echo
cat "${RUNTIME_FILE}"

echo
cat "${HOSTS_FILE}"
