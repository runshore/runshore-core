#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "=================================================="
echo " INFRASTRUCTURE DEPLOYMENT"
echo "=================================================="

echo
echo "[STEP 1] Generate SSH key"
echo

bash "${SCRIPT_DIR}/generate_ssh_key.sh"

echo
echo "[STEP 2] Terraform apply"
echo

bash "${SCRIPT_DIR}/terraform_apply.sh"

echo
echo "[STEP 3] Generate runtime inventory"
echo

bash "${SCRIPT_DIR}/generate_inventory.sh"

echo
echo "[STEP 4] Wait for EC2 readiness"
echo

bash "${SCRIPT_DIR}/wait_for_ec2.sh"

echo
echo "=================================================="
echo " INFRASTRUCTURE READY"
echo "=================================================="
