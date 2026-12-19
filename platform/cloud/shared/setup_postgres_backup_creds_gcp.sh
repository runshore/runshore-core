#!/usr/bin/env bash
sed_inplace() { if sed --version >/dev/null 2>&1; then sed -i "$@"; else sed -i '' "$@"; fi; }  # GNU (Linux) or BSD (macOS) sed
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"   # repo root (platform/cloud/shared is 3 folders down)

REGION="${GCP_REGION:-europe-west2}"
SERVICE_ACCOUNT_NAME="postgres-backup-svc"
SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/postgres_secrets.env"   # own file, like MySQL / MongoDB -- not ADMIN
bash "${ROOT_DIR}/platform/cloud/shared/migrate_postgres_backup_creds.sh" || true
KEY_FILE_DIR="${ROOT_DIR}/shared/secrets/runtime"
KEY_FILE="${KEY_FILE_DIR}/postgres_gcp_backup_key.json"

# Bucket name: generated ONCE, persisted, reused on every subsequent run
# -- same rationale as setup_postgres_backup_creds.sh (AWS): project ID
# (GCS's account-ID-equivalent uniqueness guarantee) + epoch, persisted
# so destroy/verify-teardown can find the same bucket a previous run
# created, rather than generating a fresh, undiscoverable name every time.
if [[ -f "${SECRETS_ENV}" ]] && grep -q "^POSTGRES_GCP_BACKUP_BUCKET=" "${SECRETS_ENV}" 2>/dev/null; then
    BUCKET="$(grep "^POSTGRES_GCP_BACKUP_BUCKET=" "${SECRETS_ENV}" | cut -d= -f2-)"
    echo "[INFO] Reusing existing bucket name from ${SECRETS_ENV}: ${BUCKET}"
elif [[ -n "${POSTGRES_GCP_BACKUP_BUCKET:-}" ]]; then
    BUCKET="${POSTGRES_GCP_BACKUP_BUCKET}"
    echo "[INFO] Using explicitly-set POSTGRES_GCP_BACKUP_BUCKET: ${BUCKET}"
else
    PROJECT_ID="$(gcloud config get-value project 2>/dev/null)"
    if [[ -z "${PROJECT_ID}" || "${PROJECT_ID}" == "(unset)" ]]; then
        echo "[ERROR] No active GCP project configured (gcloud config get-value project)"
        exit 1
    fi

    # GCS bucket names must be globally unique, lowercase, 3-63 chars.
    BUCKET="postgres-db-backups-${PROJECT_ID}-$(date +%s)"
    echo "[INFO] Generating new bucket name: ${BUCKET}"
fi

mkdir -p "$(dirname "${SECRETS_ENV}")"

if [[ -f "${SECRETS_ENV}" ]] && grep -q "^POSTGRES_GCP_BACKUP_BUCKET=" "${SECRETS_ENV}"; then
    sed_inplace "s|^POSTGRES_GCP_BACKUP_BUCKET=.*|POSTGRES_GCP_BACKUP_BUCKET=${BUCKET}|" "${SECRETS_ENV}"
elif [[ -f "${SECRETS_ENV}" ]]; then
    echo "POSTGRES_GCP_BACKUP_BUCKET=${BUCKET}" >> "${SECRETS_ENV}"
else
    touch "${SECRETS_ENV}"
    echo "POSTGRES_GCP_BACKUP_BUCKET=${BUCKET}" >> "${SECRETS_ENV}"
fi

chmod 600 "${SECRETS_ENV}"

echo "=========================================="
echo " POSTGRES GCS BACKUP CREDENTIALS SETUP"
echo "=========================================="
echo

echo "[STEP 1] Bucket: ${BUCKET}"

if gcloud storage buckets describe "gs://${BUCKET}" >/dev/null 2>&1; then
    echo "[OK] Bucket already exists"
else
    echo "[INFO] Creating bucket"
    gcloud storage buckets create "gs://${BUCKET}" \
        --location="${REGION}" \
        >/dev/null
    echo "[OK] Bucket created"
fi

echo
echo "[STEP 2] Service account: ${SERVICE_ACCOUNT_NAME}"

PROJECT_ID="$(gcloud config get-value project 2>/dev/null)"
SERVICE_ACCOUNT_EMAIL="${SERVICE_ACCOUNT_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"

if gcloud iam service-accounts describe "${SERVICE_ACCOUNT_EMAIL}" >/dev/null 2>&1; then
    echo "[OK] Service account already exists"
else
    echo "[INFO] Creating service account"
    gcloud iam service-accounts create "${SERVICE_ACCOUNT_NAME}" \
        --display-name="Postgres backup service account" \
        >/dev/null
    echo "[OK] Service account created"
fi

echo
echo "[STEP 3] Bind scoped bucket roles"
source "${ROOT_DIR}/platform/lib/gcp_bucket_bind.sh"   # dbplat-gcp-sa-wait: waits for a new service account

# CNPG/Barman requires object administration for backup/WAL objects.
gcp_bind_bucket_role "${BUCKET}" "${SERVICE_ACCOUNT_EMAIL}" "roles/storage.objectAdmin"

echo "[OK] roles/storage.objectAdmin bound to gs://${BUCKET}"

# CNPG/Barman also performs bucket metadata access through the GCS API.
# In particular, barman-cloud-check-wal-archive invokes storage.buckets.get.
# roles/storage.objectAdmin does NOT grant storage.buckets.get.
#
# This bucket-scoped role supplies storage.buckets.get without granting
# project-wide Storage administration.
gcp_bind_bucket_role "${BUCKET}" "${SERVICE_ACCOUNT_EMAIL}" "roles/storage.legacyBucketReader"

echo "[OK] roles/storage.legacyBucketReader bound to gs://${BUCKET}"
echo "[OK] Scoped IAM configuration complete"

echo
echo "[STEP 4] Service account key"

# Idempotency matches the AWS pattern: reuse an existing, locally-
# recorded key file instead of treating "already have a key" as fatal
# -- this script runs on every deploy, not just once interactively.
# dbplat-gcp-key-check: a saved key is reused only while GCP still has it. When the
# service account was deleted and recreated, its old keys are gone and every WAL
# upload fails with "invalid_grant: Invalid JWT Signature" (seen 27 Oct). The stale
# file is set aside (never printed) and a new key is created.
if [[ -f "${KEY_FILE}" ]]; then
    SAVED_KEY_ID="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("private_key_id",""))' "${KEY_FILE}" 2>/dev/null || true)"
    if ! GCP_KEY_IDS="$(gcloud iam service-accounts keys list --iam-account="${SERVICE_ACCOUNT_EMAIL}" \
        --managed-by=user --format='value(name.basename())' 2>/dev/null)"; then
        echo "[WARN] Could not ask GCP for the service account's keys -- keeping the saved key file"
        GCP_KEY_IDS="${SAVED_KEY_ID}"
    fi
    if [[ -n "${SAVED_KEY_ID}" ]] && grep -qx "${SAVED_KEY_ID}" <<< "${GCP_KEY_IDS}"; then
        echo "[OK] Reusing existing key file (GCP still has key ${SAVED_KEY_ID:0:8}...): ${KEY_FILE}"
    else
        STALE="${KEY_FILE}.stale-$(date -u +%Y%m%d%H%M%S)"
        mv "${KEY_FILE}" "${STALE}"
        echo "[WARN] Saved key ${SAVED_KEY_ID:0:8}... no longer exists in GCP -- set aside as $(basename "${STALE}")"
    fi
fi
if [[ ! -f "${KEY_FILE}" ]]; then
    echo "[INFO] Creating new service account key"

    mkdir -p "${KEY_FILE_DIR}"

    gcloud iam service-accounts keys create "${KEY_FILE}" \
        --iam-account="${SERVICE_ACCOUNT_EMAIL}" \
        >/dev/null

    chmod 600 "${KEY_FILE}"

    echo "[OK] Key created and written to ${KEY_FILE}, permissions set to 600"
fi

echo
echo "[STEP 5] Record key file path in ${SECRETS_ENV}"

if [[ -f "${SECRETS_ENV}" ]] && grep -q "^POSTGRES_GCP_KEY_FILE=" "${SECRETS_ENV}"; then
    sed_inplace "s|^POSTGRES_GCP_KEY_FILE=.*|POSTGRES_GCP_KEY_FILE=${KEY_FILE}|" "${SECRETS_ENV}"
else
    {
        echo "# GCP Postgres backup credentials, generated by setup_postgres_backup_creds_gcp.sh on $(date -u +%Y-%m-%dT%H:%M:%SZ)"
        echo "# This file is gitignored — never commit it."
        echo "POSTGRES_GCP_KEY_FILE=${KEY_FILE}"
    } >> "${SECRETS_ENV}"
fi

chmod 600 "${SECRETS_ENV}"

echo "[OK] Written"

echo
echo "=========================================="
echo " SETUP COMPLETE"
echo "=========================================="
echo "Bucket IAM:"
echo "  - roles/storage.objectAdmin"
echo "  - roles/storage.legacyBucketReader"
echo
echo "Nothing sensitive was printed to this terminal — the key only exists"
echo "inside ${KEY_FILE}."
