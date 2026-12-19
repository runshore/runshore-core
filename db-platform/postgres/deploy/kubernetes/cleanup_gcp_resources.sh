#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# cleanup_gcp_resources.sh
#
# Purpose:
#   Remove PostgreSQL-owned GCP backup resources created by this repository.
#
# Ownership boundary:
#   ONLY PostgreSQL's dedicated backup service account is removed here.
#
# This script is:
#   - provider-specific
#   - idempotent
#   - project-scoped
#   - safe to rerun
#
# It does NOT delete:
#   - GKE
#   - VPCs
#   - subnets
#   - firewall rules
#   - disks
#   - forwarding rules
#   - unrelated service accounts
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"

###############################################################################
# Configuration
###############################################################################

GCP_PROJECT="${GCP_PROJECT:-${GOOGLE_CLOUD_PROJECT:-}}"

SERVICE_ACCOUNT_NAME="${POSTGRES_GCP_BACKUP_SERVICE_ACCOUNT:-postgres-backup-svc}"

if [[ -z "${GCP_PROJECT}" ]]; then
    echo "[ERROR] GCP project is not configured."
    echo
    echo "Set GCP_PROJECT or GOOGLE_CLOUD_PROJECT before running this script."
    exit 1
fi

SERVICE_ACCOUNT_EMAIL="${SERVICE_ACCOUNT_NAME}@${GCP_PROJECT}.iam.gserviceaccount.com"

KEY_FILE="${ROOT_DIR}/shared/secrets/runtime/postgres_gcp_backup_key.json"

###############################################################################
# Preconditions
###############################################################################

command -v gcloud >/dev/null 2>&1 || {
    echo "[ERROR] gcloud is not installed."
    exit 1
}

echo
echo "=================================================="
echo " PostgreSQL GCP Resource Cleanup"
echo "=================================================="
echo
echo "[INFO] Project         : ${GCP_PROJECT}"
echo "[INFO] Service account : ${SERVICE_ACCOUNT_EMAIL}"
echo

###############################################################################
# Confirm active project
###############################################################################

ACTIVE_PROJECT="$(
    gcloud config get-value project 2>/dev/null || true
)"

if [[ -n "${ACTIVE_PROJECT}" && "${ACTIVE_PROJECT}" != "(unset)" ]]; then
    if [[ "${ACTIVE_PROJECT}" != "${GCP_PROJECT}" ]]; then
        echo "[ERROR] Active gcloud project does not match configured project."
        echo
        echo "[ERROR] Active   : ${ACTIVE_PROJECT}"
        echo "[ERROR] Expected : ${GCP_PROJECT}"
        exit 1
    fi
fi

###############################################################################
# Verify service account belongs to this project
###############################################################################

echo "[1/3] Checking PostgreSQL backup service account..."

if gcloud iam service-accounts describe \
    "${SERVICE_ACCOUNT_EMAIL}" \
    --project="${GCP_PROJECT}" \
    >/dev/null 2>&1
then
    echo "[FOUND] ${SERVICE_ACCOUNT_EMAIL}"
else
    echo "[OK] PostgreSQL GCP service account already absent."
fi

###############################################################################
# Delete service account
###############################################################################

echo
echo "[2/3] Removing PostgreSQL GCP service account..."

if gcloud iam service-accounts describe \
    "${SERVICE_ACCOUNT_EMAIL}" \
    --project="${GCP_PROJECT}" \
    >/dev/null 2>&1
then
    gcloud iam service-accounts delete \
        "${SERVICE_ACCOUNT_EMAIL}" \
        --project="${GCP_PROJECT}" \
        --quiet

    echo "[OK] PostgreSQL GCP service account deleted."
else
    echo "[OK] Service account already deleted."
fi

###############################################################################
# Remove local credential artifact
###############################################################################

echo
echo "[3/3] Removing local PostgreSQL GCP credential artifact..."

if [[ -f "${KEY_FILE}" ]]; then
    rm -f "${KEY_FILE}"
    echo "[OK] Removed ${KEY_FILE}"
else
    echo "[OK] No PostgreSQL GCP credential artifact present."
fi

###############################################################################
# Verification
###############################################################################

echo
echo "=================================================="
echo " Verification"
echo "=================================================="

if gcloud iam service-accounts describe \
    "${SERVICE_ACCOUNT_EMAIL}" \
    --project="${GCP_PROJECT}" \
    >/dev/null 2>&1
then
    echo "[FAIL] PostgreSQL GCP service account still exists."
    exit 1
else
    echo "[PASS] PostgreSQL GCP service account absent."
fi

if [[ -f "${KEY_FILE}" ]]; then
    echo "[FAIL] PostgreSQL GCP credential artifact still exists."
    exit 1
else
    echo "[PASS] PostgreSQL GCP credential artifact absent."
fi

echo
echo "=================================================="
echo " POSTGRES GCP CLEANUP PASSED"
echo "=================================================="
echo
