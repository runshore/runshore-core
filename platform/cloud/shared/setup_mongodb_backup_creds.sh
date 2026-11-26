#!/usr/bin/env bash
sed_inplace() { if sed --version >/dev/null 2>&1; then sed -i "$@"; else sed -i '' "$@"; fi; }  # GNU (Linux) or BSD (macOS) sed
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"   # repo root (platform/cloud/shared is 3 folders down)
REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-$(aws configure get region 2>/dev/null || true)}}"
REGION="${REGION:-${AWS_REGION:-eu-west-2}}"   # your AWS region; eu-west-2 only when none is set
IAM_USER="mongodb-backup-svc"
POLICY_FILE="${ROOT_DIR}/platform/cloud/aws/iam/mongodb-backup-policy.json"
SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/mongodb_secrets.env"

# Bucket name: generated ONCE, persisted, reused on every subsequent run —
# same rationale as setup_postgres_backup_creds.sh (account ID + epoch for
# real uniqueness, persisted so destroy/verify-teardown can find it again).
if [[ -f "${SECRETS_ENV}" ]] && grep -q "^MONGODB_BACKUP_BUCKET=" "${SECRETS_ENV}" 2>/dev/null; then
    BUCKET="$(grep "^MONGODB_BACKUP_BUCKET=" "${SECRETS_ENV}" | cut -d= -f2-)"
    echo "[INFO] Reusing existing bucket name from ${SECRETS_ENV}: ${BUCKET}"
elif [[ -n "${MONGODB_BACKUP_BUCKET:-}" ]]; then
    BUCKET="${MONGODB_BACKUP_BUCKET}"
    echo "[INFO] Using explicitly-set MONGODB_BACKUP_BUCKET: ${BUCKET}"
else
    ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
    BUCKET="mongodb-db-backups-${ACCOUNT_ID}-$(date +%s)"
    echo "[INFO] Generating new bucket name: ${BUCKET}"
fi

mkdir -p "$(dirname "${SECRETS_ENV}")"
if [[ -f "${SECRETS_ENV}" ]] && grep -q "^MONGODB_BACKUP_BUCKET=" "${SECRETS_ENV}"; then
    sed_inplace "s|^MONGODB_BACKUP_BUCKET=.*|MONGODB_BACKUP_BUCKET=${BUCKET}|" "${SECRETS_ENV}"
elif [[ -f "${SECRETS_ENV}" ]]; then
    echo "MONGODB_BACKUP_BUCKET=${BUCKET}" >> "${SECRETS_ENV}"
else
    touch "${SECRETS_ENV}"
    echo "MONGODB_BACKUP_BUCKET=${BUCKET}" >> "${SECRETS_ENV}"
fi
chmod 600 "${SECRETS_ENV}"

echo "=========================================="
echo " MONGODB S3 BACKUP CREDENTIALS SETUP"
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

# Same fix already proven necessary for Postgres: the policy file is a
# template with a literal placeholder — substitute the real bucket name
# before applying, or the resulting policy grants zero real access.
RENDERED_POLICY="$(mktemp)"
sed "s|YOUR-BACKUP-BUCKET-NAME|${BUCKET}|g" "${POLICY_FILE}" > "${RENDERED_POLICY}"

aws iam put-user-policy \
    --user-name "${IAM_USER}" \
    --policy-name mongodb-backup-s3-access \
    --policy-document "file://${RENDERED_POLICY}"

rm -f "${RENDERED_POLICY}"
echo "[OK] Policy attached, scoped to ${BUCKET} (idempotent — put-user-policy overwrites, doesn't duplicate)"
echo
echo "[STEP 4] Access key"
EXISTING_KEYS="$(aws iam list-access-keys --user-name "${IAM_USER}" --query 'AccessKeyMetadata[].AccessKeyId' --output text)"

# Same idempotency fix already proven necessary for Postgres: reuse an
# existing, locally-recorded key instead of treating "a key already
# exists" as unconditionally fatal — this script is called on every
# deploy, not just once interactively.
EXISTING_LOCAL_KEY_ID=""

if [[ -f "${SECRETS_ENV}" ]]; then
    LOCAL_ACCESS_KEY_COUNT="$(
        grep -c '^AWS_ACCESS_KEY_ID=' "${SECRETS_ENV}" || true
    )"
    LOCAL_SECRET_KEY_COUNT="$(
        grep -c '^AWS_SECRET_ACCESS_KEY=' "${SECRETS_ENV}" || true
    )"

    if [[ "${LOCAL_ACCESS_KEY_COUNT}" != "${LOCAL_SECRET_KEY_COUNT}" ]]; then
        echo "[ERROR] AWS access-key and secret-key entry counts differ."
        exit 1
    fi

    if [[ "${LOCAL_ACCESS_KEY_COUNT}" != "0" &&
          "${LOCAL_ACCESS_KEY_COUNT}" != "1" ]]; then
        echo "[ERROR] Duplicate AWS credentials in ${SECRETS_ENV}."
        echo "[ERROR] Reconcile credentials before running setup."
        exit 1
    fi

    if [[ "${LOCAL_ACCESS_KEY_COUNT}" == "1" ]]; then
        EXISTING_LOCAL_KEY_ID="$(
            grep '^AWS_ACCESS_KEY_ID=' "${SECRETS_ENV}" |
            cut -d= -f2-
        )"

        EXISTING_LOCAL_SECRET_KEY="$(
            grep '^AWS_SECRET_ACCESS_KEY=' "${SECRETS_ENV}" |
            cut -d= -f2-
        )"

        if [[ -z "${EXISTING_LOCAL_KEY_ID}" ||
              -z "${EXISTING_LOCAL_SECRET_KEY}" ]]; then
            echo "[ERROR] AWS credential entry is empty."
            exit 1
        fi
    fi
fi

if [[ -n "${EXISTING_KEYS}" ]] && [[ -n "${EXISTING_LOCAL_KEY_ID}" ]] && grep -qw "${EXISTING_LOCAL_KEY_ID}" <<< "${EXISTING_KEYS}"; then
    echo "[OK] Reusing existing access key recorded in ${SECRETS_ENV}."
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
# Replace AWS credential entries instead of appending duplicates.
SECRETS_TMP="$(mktemp "${SECRETS_ENV}.XXXXXX")"

if [[ -f "${SECRETS_ENV}" ]]; then
    if ! awk '
        !/^AWS_ACCESS_KEY_ID=/ &&
        !/^AWS_SECRET_ACCESS_KEY=/
    ' "${SECRETS_ENV}" > "${SECRETS_TMP}"; then
        rm -f "${SECRETS_TMP}"
        echo "[ERROR] Could not preserve existing settings."
        exit 1
    fi
fi

{
    printf 'AWS_ACCESS_KEY_ID=%s\n' "${ACCESS_KEY_ID}"
    printf 'AWS_SECRET_ACCESS_KEY=%s\n' "${SECRET_ACCESS_KEY}"
} >> "${SECRETS_TMP}"

chmod 600 "${SECRETS_TMP}"
mv -f "${SECRETS_TMP}" "${SECRETS_ENV}"
echo "[OK] Written, permissions set to 600"
echo
echo "=========================================="
echo " SETUP COMPLETE"
echo "=========================================="
echo "Nothing sensitive was printed to this terminal — the key only exists"
echo "inside ${SECRETS_ENV}."
