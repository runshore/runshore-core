#!/usr/bin/env bash
sed_inplace() { if sed --version >/dev/null 2>&1; then sed -i "$@"; else sed -i '' "$@"; fi; }  # GNU (Linux) or BSD (macOS) sed
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"   # repo root (platform/cloud/shared is 3 folders down)
REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-$(aws configure get region 2>/dev/null || true)}}"
REGION="${REGION:-${AWS_REGION:-eu-west-2}}"   # your AWS region; eu-west-2 only when none is set
IAM_USER="postgres-backup-svc"
POLICY_FILE="${ROOT_DIR}/platform/cloud/aws/iam/postgres-backup-policy.json"
SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/postgres_secrets.env"   # own file, like MySQL / MongoDB -- not ADMIN
bash "${ROOT_DIR}/platform/cloud/shared/migrate_postgres_backup_creds.sh" || true

# Bucket name: generated ONCE (account ID + epoch, both real uniqueness
# guarantees — account ID rules out colliding with anyone else's AWS
# account, epoch rules out colliding with a previous run's bucket of the
# same name, e.g. one left behind by an incomplete teardown), then
# PERSISTED to secrets.env and reused on every subsequent run. This is
# deliberately NOT `$(date +%s)` computed fresh each time — that would
# make this script generate a different name on every run, and nothing
# downstream (destroy_aws_platform.sh, main.go's Verify Teardown) would
# ever be able to find the bucket a previous run actually created.
if [[ -f "${SECRETS_ENV}" ]] && grep -q "^POSTGRES_BACKUP_BUCKET=" "${SECRETS_ENV}" 2>/dev/null; then
    BUCKET="$(grep "^POSTGRES_BACKUP_BUCKET=" "${SECRETS_ENV}" | cut -d= -f2-)"
    echo "[INFO] Reusing existing bucket name from ${SECRETS_ENV}: ${BUCKET}"
elif [[ -n "${POSTGRES_BACKUP_BUCKET:-}" ]]; then
    BUCKET="${POSTGRES_BACKUP_BUCKET}"
    echo "[INFO] Using explicitly-set POSTGRES_BACKUP_BUCKET: ${BUCKET}"
else
    ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
    BUCKET="postgres-db-backups-${ACCOUNT_ID}-$(date +%s)"
    echo "[INFO] Generating new bucket name: ${BUCKET}"
fi

# Persist immediately, independent of the access-key logic below — Step 4
# exits early if a key already exists, which would otherwise skip Step 5
# entirely and leave a newly-generated bucket name unpersisted on a
# secrets.env that predates this fix (has keys, no bucket line yet).
mkdir -p "$(dirname "${SECRETS_ENV}")"
if [[ -f "${SECRETS_ENV}" ]] && grep -q "^POSTGRES_BACKUP_BUCKET=" "${SECRETS_ENV}"; then
    sed_inplace "s|^POSTGRES_BACKUP_BUCKET=.*|POSTGRES_BACKUP_BUCKET=${BUCKET}|" "${SECRETS_ENV}"
elif [[ -f "${SECRETS_ENV}" ]]; then
    echo "POSTGRES_BACKUP_BUCKET=${BUCKET}" >> "${SECRETS_ENV}"
else
    touch "${SECRETS_ENV}"
    echo "POSTGRES_BACKUP_BUCKET=${BUCKET}" >> "${SECRETS_ENV}"
fi
chmod 600 "${SECRETS_ENV}"

echo "=========================================="
echo " POSTGRES S3 BACKUP CREDENTIALS SETUP"
echo "=========================================="
echo
echo "[STEP 1] Bucket: ${BUCKET}"
if aws s3api head-bucket --bucket "${BUCKET}" 2>/dev/null; then
    echo "[OK] Bucket already exists"
else
    echo "[INFO] Creating bucket"
    aws s3api create-bucket \
        --bucket "${BUCKET}" \
        --region "${REGION}" \
        --create-bucket-configuration LocationConstraint="${REGION}"
    echo "[OK] Bucket created"
fi
echo
echo "[STEP 2] IAM user: ${IAM_USER}"
if aws iam get-user --user-name "${IAM_USER}" >/dev/null 2>&1; then
    echo "[OK] User already exists"
else
    echo "[INFO] Creating user"
    aws iam create-user --user-name "${IAM_USER}"
    echo "[OK] User created"
fi
echo
echo "[STEP 3] Attach scoped policy"
if [[ ! -f "${POLICY_FILE}" ]]; then
    echo "[ERROR] Policy file not found: ${POLICY_FILE}"
    exit 1
fi

# FIX: the policy file is a template containing the literal placeholder
# YOUR-BACKUP-BUCKET-NAME. The previous version of this script applied it
# verbatim via `file://${POLICY_FILE}`, which meant the IAM user's policy
# was scoped to a bucket named "YOUR-BACKUP-BUCKET-NAME" that never
# existed — silently granting zero real S3 access, even though the
# `put-user-policy` call itself succeeded with no error. Substitute the
# real bucket name into a temp copy before applying.
RENDERED_POLICY="$(mktemp)"
sed "s|YOUR-BACKUP-BUCKET-NAME|${BUCKET}|g" "${POLICY_FILE}" > "${RENDERED_POLICY}"

aws iam put-user-policy \
    --user-name "${IAM_USER}" \
    --policy-name postgres-backup-s3-access \
    --policy-document "file://${RENDERED_POLICY}"

rm -f "${RENDERED_POLICY}"
echo "[OK] Policy attached, scoped to ${BUCKET} (idempotent — put-user-policy overwrites, doesn't duplicate)"
echo
echo "[STEP 4] Access key"
EXISTING_KEYS="$(aws iam list-access-keys --user-name "${IAM_USER}" --query 'AccessKeyMetadata[].AccessKeyId' --output text)"

# Idempotency fix: this script is now called on every deploy (not just
# interactive first-time setup), so "a key already exists" can no longer
# be treated as unconditionally fatal — that broke every second deploy
# run outright. If secrets.env already has AWS_ACCESS_KEY_ID and it
# matches one of the keys AWS reports for this user, we already have
# valid, matching credentials — skip creation and reuse them. Only stop
# and warn in the genuinely ambiguous case: a key exists in AWS but we
# have no local record of it (e.g. secrets.env was deleted/reset while
# the IAM key survived) — creating a second key there is safe, but we
# don't silently guess which of two real keys is "the right one," so
# that specific case still requires a human decision.
EXISTING_LOCAL_KEY_ID=""
if [[ -f "${SECRETS_ENV}" ]] && grep -q "^AWS_ACCESS_KEY_ID=" "${SECRETS_ENV}" 2>/dev/null; then
    EXISTING_LOCAL_KEY_ID="$(grep "^AWS_ACCESS_KEY_ID=" "${SECRETS_ENV}" | cut -d= -f2-)"
fi

if [[ -n "${EXISTING_KEYS}" ]] && [[ -n "${EXISTING_LOCAL_KEY_ID}" ]] && grep -qw "${EXISTING_LOCAL_KEY_ID}" <<< "${EXISTING_KEYS}"; then
    echo "[OK] Reusing existing access key already recorded in ${SECRETS_ENV}: ${EXISTING_LOCAL_KEY_ID}"
    echo
    echo "=========================================="
    echo " SETUP COMPLETE (credentials already present)"
    echo "=========================================="
    exit 0
fi

if [[ -n "${EXISTING_KEYS}" ]]; then
    echo "[WARN] ${IAM_USER} already has an access key (${EXISTING_KEYS}),"
    echo "[WARN] but it does not match anything recorded in ${SECRETS_ENV}."
    echo "[WARN] AWS allows a maximum of 2 keys per user. This script will not"
    echo "[WARN] create a new one automatically to avoid orphaning a key you"
    echo "[WARN] may still be using elsewhere. Delete the old key first if you"
    echo "[WARN] need a fresh one:"
    echo "         aws iam delete-access-key --user-name ${IAM_USER} --access-key-id <id>"
    exit 1
fi
KEY_JSON="$(aws iam create-access-key --user-name "${IAM_USER}" --output json)"
ACCESS_KEY_ID="$(echo "${KEY_JSON}" | python3 -c 'import sys,json; print(json.load(sys.stdin)["AccessKey"]["AccessKeyId"])')"
SECRET_ACCESS_KEY="$(echo "${KEY_JSON}" | python3 -c 'import sys,json; print(json.load(sys.stdin)["AccessKey"]["SecretAccessKey"])')"
echo "[OK] Access key created"
echo
echo "[STEP 5] Write AWS credentials to ${SECRETS_ENV}"
{
    echo "# Generated by setup_postgres_backup_creds.sh on $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "# This file is gitignored — never commit it."
    echo "AWS_ACCESS_KEY_ID=${ACCESS_KEY_ID}"
    echo "AWS_SECRET_ACCESS_KEY=${SECRET_ACCESS_KEY}"
} >> "${SECRETS_ENV}"
chmod 600 "${SECRETS_ENV}"
echo "[OK] Written, permissions set to 600"
echo
echo "=========================================="
echo " SETUP COMPLETE"
echo "=========================================="
echo "Nothing sensitive was printed to this terminal — the key only exists"
echo "inside ${SECRETS_ENV}."
