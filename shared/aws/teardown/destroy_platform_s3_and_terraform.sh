#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="${HOME}/platform-orchestration-next"

TF_DIR="${ROOT_DIR}/platform/cloud/terraform/live/dev"

S3_TEARDOWN_SCRIPT="${ROOT_DIR}/shared/aws/teardown/empty_terraform_s3_bucket.sh"

BUCKETS=(
    YOUR-BACKUP-BUCKET-NAME
    YOUR-BACKUP-BUCKET-NAME
)

echo "=================================================="
echo " DESTROY S3 BACKUPS AND TERRAFORM PLATFORM"
echo "=================================================="

############################################
# STEP 1 — Validate prerequisites
############################################

echo
echo "[STEP 1] Validate prerequisites"
echo

command -v terraform >/dev/null
command -v aws >/dev/null

if [[ ! -x "${S3_TEARDOWN_SCRIPT}" ]]
then
    echo "[ERROR] Missing executable script:"
    echo
    echo "  ${S3_TEARDOWN_SCRIPT}"
    exit 1
fi

echo "[OK] Prerequisites validated"

############################################
# STEP 2 — Empty versioned S3 buckets
############################################

echo
echo "[STEP 2] Empty versioned S3 buckets"
echo

for bucket in "${BUCKETS[@]}"
do
    echo
    echo "[INFO] Processing bucket: ${bucket}"
    echo

    bash "${S3_TEARDOWN_SCRIPT}" "${bucket}" \
    || true
done

echo
echo "[OK] S3 cleanup complete"

############################################
# STEP 3 — Terraform destroy
############################################

echo
echo "[STEP 3] Terraform destroy"
echo

terraform -chdir="${TF_DIR}" init

terraform -chdir="${TF_DIR}" destroy \
-auto-approve

echo
echo "[OK] Terraform destroy complete"

############################################
# COMPLETE
############################################

echo
echo "=================================================="
echo " PLATFORM DESTROY COMPLETE"
echo "=================================================="

