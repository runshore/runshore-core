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

TERRAFORM_DIR="${CLOUD_ROOT}/terraform/live/dev"

if [[ ! -d "${TERRAFORM_DIR}" ]]
then
    echo "[ERROR] Terraform directory missing"
    echo "[ERROR] ${TERRAFORM_DIR}"
    exit 1
fi

terraform -chdir="${TERRAFORM_DIR}" init

terraform -chdir="${TERRAFORM_DIR}" fmt -recursive

terraform -chdir="${TERRAFORM_DIR}" validate

terraform -chdir="${TERRAFORM_DIR}" apply -auto-approve
