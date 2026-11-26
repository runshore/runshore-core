#!/usr/bin/env bash
###############################################################################
# MongoDB (PSMDB) -- Google Cloud Storage backup storage
#
# Called by deploy_cluster.sh when CLOUD_PROVIDER=gcp. PSMDB backups (PBM)
# write to GCS through its S3-compatible endpoint with an HMAC key:
#   - service account mongodb-backup-svc (created once)
#   - bucket mongodb-db-backups-<project number> (created once, private,
#     uniform access) with roles/storage.objectAdmin for that account
#   - one HMAC key for that account, created once and REUSED while it is
#     still ACTIVE (the secret is only shown at creation, so it is kept)
#   - MONGODB_GCS_BUCKET / _ACCESS_KEY / _SECRET_KEY written to
#     shared/secrets/runtime/mongodb_secrets.env (git-ignored, mode 600)
# Idempotent. Never prints the secret.
###############################################################################
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/mongodb_secrets.env"
SERVICE_ACCOUNT_NAME="${MONGODB_GCP_BACKUP_SERVICE_ACCOUNT:-mongodb-backup-svc}"
BUCKET_PREFIX="${MONGODB_GCP_BACKUP_BUCKET_PREFIX:-mongodb-db-backups}"
BUCKET_LOCATION="${GCP_REGION:-europe-west2}"

command -v gcloud >/dev/null 2>&1 || { echo "[ERROR] gcloud CLI is required."; exit 1; }

GCP_PROJECT="${GCP_PROJECT:-${GOOGLE_CLOUD_PROJECT:-}}"
if [[ -z "${GCP_PROJECT}" || "${GCP_PROJECT}" == "(unset)" ]]; then
    GCP_PROJECT="$(gcloud config get-value project 2>/dev/null || true)"
fi
[[ -n "${GCP_PROJECT}" && "${GCP_PROJECT}" != "(unset)" ]] || { echo "[ERROR] GCP project is not configured (ADMIN or gcloud)."; exit 1; }

mkdir -p "$(dirname "${SECRETS_ENV}")"
touch "${SECRETS_ENV}"
chmod 600 "${SECRETS_ENV}"

current() { grep "^$1=" "${SECRETS_ENV}" 2>/dev/null | tail -1 | cut -d= -f2- || true; }

upsert() {
    python3 - "${SECRETS_ENV}" "$1" "$2" <<'PY'
import sys
path, key, val = sys.argv[1:4]
lines = open(path).read().splitlines()
out, done = [], False
for l in lines:
    if l.startswith(key + "="):
        if not done:
            out.append(key + "=" + val); done = True
        continue
    out.append(l)
if not done:
    out.append(key + "=" + val)
open(path, "w").write("\n".join(out) + "\n")
PY
}

SA_EMAIL="${SERVICE_ACCOUNT_NAME}@${GCP_PROJECT}.iam.gserviceaccount.com"
BUCKET="$(current MONGODB_GCS_BUCKET)"
if [[ -z "${BUCKET}" ]]; then
    PROJECT_NUMBER="$(gcloud projects describe "${GCP_PROJECT}" --format='value(projectNumber)')"
    [[ -n "${PROJECT_NUMBER}" ]] || { echo "[ERROR] Unable to read the GCP project number."; exit 1; }
    BUCKET="${BUCKET_PREFIX}-${PROJECT_NUMBER}"
fi

echo
echo "=================================================="
echo " MONGODB GCS BACKUP STORAGE"
echo "=================================================="
echo "[INFO] Project         : ${GCP_PROJECT}"
echo "[INFO] Service account : ${SA_EMAIL}"
echo "[INFO] Bucket          : ${BUCKET} (${BUCKET_LOCATION})"
echo "[INFO] Endpoint        : https://storage.googleapis.com"
echo

echo "[STEP 1] Service account"
if gcloud iam service-accounts describe "${SA_EMAIL}" --project="${GCP_PROJECT}" >/dev/null 2>&1; then
    echo "[OK] Service account exists"
else
    gcloud iam service-accounts create "${SERVICE_ACCOUNT_NAME}" --project="${GCP_PROJECT}" \
        --display-name="MongoDB backup service account" >/dev/null
    echo "[OK] Service account created"
fi

echo "[STEP 2] Bucket"
if gcloud storage buckets describe "gs://${BUCKET}" --project="${GCP_PROJECT}" >/dev/null 2>&1; then
    echo "[OK] Bucket exists"
else
    gcloud storage buckets create "gs://${BUCKET}" --project="${GCP_PROJECT}" \
        --location="${BUCKET_LOCATION}" --uniform-bucket-level-access >/dev/null
    echo "[OK] Bucket created"
fi
source "${ROOT_DIR}/platform/lib/gcp_bucket_bind.sh"   # dbplat-gcp-sa-wait: waits for a new service account
gcp_bind_bucket_role "${BUCKET}" "${SA_EMAIL}" "roles/storage.objectAdmin" "${GCP_PROJECT}"
echo "[OK] Service account has object access"

echo "[STEP 3] HMAC key"
ACCESS="$(current MONGODB_GCS_ACCESS_KEY)"
SECRET="$(current MONGODB_GCS_SECRET_KEY)"
STATE=""
if [[ -n "${ACCESS}" ]]; then
    STATE="$(gcloud storage hmac describe "${ACCESS}" --project="${GCP_PROJECT}" --format='value(state)' 2>/dev/null || true)"
fi
if [[ -n "${ACCESS}" && -n "${SECRET}" && "${STATE}" == "ACTIVE" ]]; then
    echo "[OK] Reusing active HMAC key ${ACCESS}"
else
    OUT="$(gcloud storage hmac create "${SA_EMAIL}" --project="${GCP_PROJECT}" --format=json)"
    read -r ACCESS SECRET < <(printf '%s' "${OUT}" | python3 -c '
import json, sys
d = json.load(sys.stdin)
def find(o, k):
    if isinstance(o, dict):
        if k in o: return o[k]
        for v in o.values():
            r = find(v, k)
            if r: return r
    return None
print(find(d, "accessId") or "", find(d, "secret") or "")
')
    [[ -n "${ACCESS}" && -n "${SECRET}" ]] || { echo "[ERROR] Could not create an HMAC key for ${SA_EMAIL}"; exit 1; }
    echo "[OK] HMAC key created: ${ACCESS} (secret not shown)"
    echo "[INFO] Waiting 15s for the new key to become usable"
    sleep "${MONGODB_GCS_HMAC_WAIT:-15}"
fi

echo "[STEP 4] Record in ${SECRETS_ENV#${ROOT_DIR}/}"
upsert MONGODB_GCS_BUCKET "${BUCKET}"
upsert MONGODB_GCS_ACCESS_KEY "${ACCESS}"
upsert MONGODB_GCS_SECRET_KEY "${SECRET}"
chmod 600 "${SECRETS_ENV}"
echo "[OK] MONGODB_GCS_BUCKET, MONGODB_GCS_ACCESS_KEY, MONGODB_GCS_SECRET_KEY saved (mode 600)"
echo
echo "[OK] MongoDB GCS backup storage ready"
