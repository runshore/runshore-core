#!/usr/bin/env bash
# VALIDATE for azure: if no cluster is deployed, say so and finish OK;
# otherwise run the real validation (platform/cloud/azure/bootstrap/validate.sh).
# Repo root is four folders up (orchestrator -> azure -> cloud -> platform -> root).
set -Eeuo pipefail
# Region for this cloud (setup / ADMIN); refuses a cluster DEPLOY into a new region while the old one exists
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/cloud_region.sh" azure validate "${1:-}" || exit 1
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
cd "${ROOT_DIR}"
# Connect the azure CLI from setup / ADMIN and check it is ready to deploy (same check as DEPLOY).
bash "${ROOT_DIR}/platform/lib/cloud_login.sh" azure || exit 1
# Terraform state in the cloud account + kubectl connected (works from any machine).
bash "${ROOT_DIR}/platform/lib/cloud_platform_access.sh" azure || exit 1
source "${ROOT_DIR}/platform/lib/cluster_deployed_guard.sh"
skip_validate_if_not_deployed azure
TARGET="${ROOT_DIR}/platform/cloud/azure/bootstrap/validate.sh"
[[ -f "${TARGET}" ]] || { echo "[ERROR] azure validate missing: ${TARGET}"; exit 1; }
exec bash "${TARGET}" "$@"
