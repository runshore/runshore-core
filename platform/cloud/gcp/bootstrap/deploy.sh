#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo
echo "=================================================="
echo " GCP PLATFORM DEPLOY"
echo "=================================================="

# enough vCPU quota for 3 x 4 vCPU nodes? (read-only; stops before anything is built)
bash "${SCRIPT_DIR}/../../../lib/cloud_capacity_check.sh" gcp || exit 1

exec "${SCRIPT_DIR}/deploy_infrastructure.sh" "$@"
