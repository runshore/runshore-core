#!/usr/bin/env bash
sed_inplace() { if sed --version >/dev/null 2>&1; then sed -i "$@"; else sed -i '' "$@"; fi; }  # GNU (Linux) or BSD (macOS) sed
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"   # repo root (platform/cloud/shared is 3 folders down)
REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-$(aws configure get region 2>/dev/null || true)}}"
REGION="${REGION:-${AWS_REGION:-eu-west-2}}"   # your AWS region; eu-west-2 only when none is set
IAM_USER="mysql-backup-svc"
POLICY_FILE="${ROOT_DIR}/platform/cloud/aws/iam/mysql-backup-policy.json"
SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/mysql_secrets.env"

# Bucket name: generated ONCE, persisted, reused on every subsequent run —
# same rationale as setup_postgres_backup_creds.sh (account ID + epoch for
# real uniqueness, persisted so destroy/verify-teardown can find it again).
if [[ -f "${SECRETS_ENV}" ]] && grep -q "^MYSQL_BACKUP_BUCKET=" "${SECRETS_ENV}" 2>/dev/null; then
    BUCKET="$(grep "^MYSQL_BACKUP_BUCKET=" "${SECRETS_ENV}" | cut -d= -f2-)"
    echo "[INFO] Reusing existing bucket name from ${SECRETS_ENV}: ${BUCKET}"
elif [[ -n "${MYSQL_BACKUP_BUCKET:-}" ]]; then
    BUCKET="${MYSQL_BACKUP_BUCKET}"
    echo "[INFO] Using explicitly-set MYSQL_BACKUP_BUCKET: ${BUCKET}"
else
    ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
    BUCKET="mysql-db-backups-${ACCOUNT_ID}-$(date +%s)"
    echo "[INFO] Generating new bucket name: ${BUCKET}"
fi

mkdir -p "$(dirname "${SECRETS_ENV}")"
if [[ -f "${SECRETS_ENV}" ]] && grep -q "^MYSQL_BACKUP_BUCKET=" "${SECRETS_ENV}"; then
    sed_inplace "s|^MYSQL_BACKUP_BUCKET=.*|MYSQL_BACKUP_BUCKET=${BUCKET}|" "${SECRETS_ENV}"
elif [[ -f "${SECRETS_ENV}" ]]; then
    echo "MYSQL_BACKUP_BUCKET=${BUCKET}" >> "${SECRETS_ENV}"
else
    touch "${SECRETS_ENV}"
    echo "MYSQL_BACKUP_BUCKET=${BUCKET}" >> "${SECRETS_ENV}"
fi
chmod 600 "${SECRETS_ENV}"

echo "=========================================="
echo " MYSQL S3 BACKUP CREDENTIALS SETUP"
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
    --policy-name mysql-backup-s3-access \
    --policy-document "file://${RENDERED_POLICY}"

rm -f "${RENDERED_POLICY}"
echo "[OK] Policy attached, scoped to ${BUCKET} (idempotent — put-user-policy overwrites, doesn't duplicate)"
echo
echo "[STEP 4] Access key"
EXISTING_KEYS="$(aws iam list-access-keys --user-name "${IAM_USER}" --query 'AccessKeyMetadata[].AccessKeyId' --output text)"

# Keep a single canonical credential pair in mysql_secrets.env.
# Verify credentials against the dedicated IAM user before reusing them.
EXISTING_LOCAL_KEY_ID="$(awk -F= '$1 == "AWS_ACCESS_KEY_ID" { v=substr($0,index($0,"=")+1) } END { print v }' "${SECRETS_ENV}")"
EXISTING_LOCAL_SECRET_KEY="$(awk -F= '$1 == "AWS_SECRET_ACCESS_KEY" { v=substr($0,index($0,"=")+1) } END { print v }' "${SECRETS_ENV}")"

AWS_ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
EXPECTED_ARN="arn:aws:iam::${AWS_ACCOUNT_ID}:user/${IAM_USER}"

verify_pair() {
    local key_id="$1"
    local secret_key="$2"
    local actual_arn

    actual_arn="$(
        (
            unset AWS_PROFILE AWS_DEFAULT_PROFILE AWS_SESSION_TOKEN
            unset AWS_ENDPOINT_URL AWS_ENDPOINT_URL_STS AWS_ENDPOINT_URL_S3
            export AWS_ACCESS_KEY_ID="${key_id}"
            export AWS_SECRET_ACCESS_KEY="${secret_key}"
            export AWS_DEFAULT_REGION="${REGION}"
            aws sts get-caller-identity --query Arn --output text 2>/dev/null
        )
    )" || return 1

    [[ "${actual_arn}" == "${EXPECTED_ARN}" ]]
}

verify_pair_with_retry() {
    local attempt
    for attempt in 1 2 3 4 5; do
        if verify_pair "$1" "$2"; then
            return 0
        fi
        [[ "${attempt}" -eq 5 ]] || sleep 2
    done
    return 1
}

write_credentials_atomic() {
    local key_id="$1"
    local secret_key="$2"
    local tmp

    umask 077
    tmp="$(mktemp "${SECRETS_ENV}.tmp.XXXXXX")"

    MYSQL_CRED_FILE="${SECRETS_ENV}" \
    MYSQL_CRED_TMP="${tmp}" \
    MYSQL_CRED_ID="${key_id}" \
    MYSQL_CRED_SECRET="${secret_key}" \
    python3 <<'PY_WRITE_MYSQL_CREDENTIALS'
import os
from pathlib import Path

source = Path(os.environ["MYSQL_CRED_FILE"])
target = Path(os.environ["MYSQL_CRED_TMP"])
key_id = os.environ["MYSQL_CRED_ID"]
secret_key = os.environ["MYSQL_CRED_SECRET"]

try:
    lines = source.read_text().splitlines()
except FileNotFoundError:
    lines = []

kept = []
for line in lines:
    lhs = line.split("=", 1)[0].strip() if "=" in line else ""
    if lhs.startswith("export "):
        lhs = lhs[len("export "):].strip()
    if lhs in {"AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY"}:
        continue
    kept.append(line)

while kept and not kept[-1].strip():
    kept.pop()

content = "\n".join(kept)
if content:
    content += "\n\n"
content += (
    f"AWS_ACCESS_KEY_ID={key_id}\n"
    f"AWS_SECRET_ACCESS_KEY={secret_key}\n"
)

target.write_text(content)
target.chmod(0o600)
PY_WRITE_MYSQL_CREDENTIALS

    chmod 600 "${tmp}"
    mv "${tmp}" "${SECRETS_ENV}"
    chmod 600 "${SECRETS_ENV}"
}

EXISTING_KEY_COUNT="$(
    printf '%s\n' "${EXISTING_KEYS}" |
    awk '{ for (i=1; i<=NF; i++) if ($i != "None") n++ } END { print n+0 }'
)"

if [[ -n "${EXISTING_LOCAL_KEY_ID}" &&
      -n "${EXISTING_LOCAL_SECRET_KEY}" ]] &&
   printf '%s\n' "${EXISTING_KEYS}" | tr '\t' '\n' |
      grep -F -x "${EXISTING_LOCAL_KEY_ID}" >/dev/null; then

    if verify_pair_with_retry "${EXISTING_LOCAL_KEY_ID}" "${EXISTING_LOCAL_SECRET_KEY}"; then
        write_credentials_atomic "${EXISTING_LOCAL_KEY_ID}" "${EXISTING_LOCAL_SECRET_KEY}"
        echo "[OK] Existing credentials verified; duplicate entries removed."
        echo "[OK] Credentials file now contains one AWS credential pair."
        exit 0
    fi

    echo "[WARN] Saved credentials did not authenticate as ${IAM_USER}."
fi

if [[ "${EXISTING_KEY_COUNT}" -ge 2 ]]; then
    echo "[ERROR] Both IAM access-key slots are already occupied."
    echo "[ERROR] No existing AWS keys were deleted and no credentials were changed."
    echo "[ERROR] Resolve the unused key before retrying provisioning."
    exit 1
fi

echo "[STEP 4] Create and verify a replacement access key"
KEY_JSON="$(aws iam create-access-key --user-name "${IAM_USER}" --output json)"
ACCESS_KEY_ID="$(echo "${KEY_JSON}" | python3 -c 'import sys,json; print(json.load(sys.stdin)["AccessKey"]["AccessKeyId"])')"
SECRET_ACCESS_KEY="$(echo "${KEY_JSON}" | python3 -c 'import sys,json; print(json.load(sys.stdin)["AccessKey"]["SecretAccessKey"])')"

if ! verify_pair_with_retry "${ACCESS_KEY_ID}" "${SECRET_ACCESS_KEY}"; then
    aws iam delete-access-key \
        --user-name "${IAM_USER}" \
        --access-key-id "${ACCESS_KEY_ID}" >/dev/null 2>&1 || true
    echo "[ERROR] The new credentials failed AWS identity verification."
    echo "[ERROR] The new key was removed; the saved credential file was not changed."
    exit 1
fi

write_credentials_atomic "${ACCESS_KEY_ID}" "${SECRET_ACCESS_KEY}"
echo "[OK] New credentials verified and saved."
echo "[OK] Duplicate AWS credential entries removed; file permissions set to 600."

echo
echo "=========================================="
echo " SETUP COMPLETE"
echo "=========================================="
echo "Credentials were verified without printing their values."
echo "The deployment's existing cluster configuration stage will synchronise the Kubernetes Secret."
