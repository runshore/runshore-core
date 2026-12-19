#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# setup_gcp_backup.sh
#
# Purpose:
#   Provision and rotate Google Cloud Storage HMAC credentials for MySQL/PXC.
#
# Storage model:
#
#   PXC
#     |
#     | S3-compatible API
#     v
#   https://storage.googleapis.com
#     |
#     v
#   Google Cloud Storage
#
# HMAC lifecycle:
#
#   1. Discover existing HMAC keys for the MySQL backup service account.
#   2. Deactivate existing ACTIVE keys.
#   3. Wait for deactivation propagation.
#   4. Delete existing INACTIVE keys.
#   5. Create exactly one new HMAC key.
#   6. Capture accessId and secret immediately.
#   7. Persist credentials to mysql_secrets.env.
#   8. Validate the resulting configuration.
#
# IMPORTANT:
#   The HMAC secret cannot be recovered after key creation.
#
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/mysql.env"

###############################################################################
# Configuration
###############################################################################

SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/mysql_secrets.env"

GCP_PROJECT="${GCP_PROJECT:-${GOOGLE_CLOUD_PROJECT:-}}"

SERVICE_ACCOUNT_NAME="${MYSQL_GCP_BACKUP_SERVICE_ACCOUNT:-mysql-backup-svc}"

BUCKET_PREFIX="${MYSQL_GCP_BACKUP_BUCKET_PREFIX:-mysql-db-backups}"

BUCKET_LOCATION="${MYSQL_GCP_BACKUP_LOCATION:-${GCP_REGION:-europe-west2}}"

HMAC_PROPAGATION_WAIT="${MYSQL_GCP_HMAC_PROPAGATION_WAIT:-180}"

###############################################################################
# Preconditions
###############################################################################

command -v gcloud >/dev/null 2>&1 || {
    echo "[ERROR] gcloud CLI is required."
    exit 1
}

command -v python3 >/dev/null 2>&1 || {
    echo "[ERROR] python3 is required."
    exit 1
}

if [[ -z "${GCP_PROJECT}" ]]; then
    GCP_PROJECT="$(
        gcloud config get-value project 2>/dev/null || true
    )"
fi

if [[ -z "${GCP_PROJECT}" || "${GCP_PROJECT}" == "(unset)" ]]; then
    echo "[ERROR] GCP project is not configured."
    echo "[ERROR] Set GCP_PROJECT or configure gcloud."
    exit 1
fi

ACTIVE_PROJECT="$(
    gcloud config get-value project 2>/dev/null || true
)"

if [[ -n "${ACTIVE_PROJECT}" &&
      "${ACTIVE_PROJECT}" != "(unset)" &&
      "${ACTIVE_PROJECT}" != "${GCP_PROJECT}" ]]; then

    echo "[ERROR] Active gcloud project does not match configured project."
    echo
    echo "[ERROR] Active   : ${ACTIVE_PROJECT}"
    echo "[ERROR] Expected : ${GCP_PROJECT}"
    exit 1
fi

SERVICE_ACCOUNT_EMAIL="${SERVICE_ACCOUNT_NAME}@${GCP_PROJECT}.iam.gserviceaccount.com"

###############################################################################
# Resolve bucket
###############################################################################

if [[ -n "${MYSQL_GCP_BACKUP_BUCKET:-}" ]]; then

    BACKUP_BUCKET="${MYSQL_GCP_BACKUP_BUCKET}"

else

    PROJECT_NUMBER="$(
        gcloud projects describe "${GCP_PROJECT}" \
            --format='value(projectNumber)'
    )"

    if [[ -z "${PROJECT_NUMBER}" ]]; then
        echo "[ERROR] Unable to determine GCP project number."
        exit 1
    fi

    BACKUP_BUCKET="${BUCKET_PREFIX}-${PROJECT_NUMBER}"

fi

###############################################################################
# Banner
###############################################################################

echo
echo "=================================================="
echo " MYSQL GCP BACKUP STORAGE SETUP"
echo "=================================================="
echo
echo "[INFO] Project         : ${GCP_PROJECT}"
echo "[INFO] Service account : ${SERVICE_ACCOUNT_EMAIL}"
echo "[INFO] Bucket          : ${BACKUP_BUCKET}"
echo "[INFO] Bucket location : ${BUCKET_LOCATION}"
echo "[INFO] Endpoint        : https://storage.googleapis.com"
echo

###############################################################################
# STEP 1 — Validate / create service account
###############################################################################

echo "[STEP 1] Validate MySQL GCP backup service account"

if gcloud iam service-accounts describe \
    "${SERVICE_ACCOUNT_EMAIL}" \
    --project="${GCP_PROJECT}" \
    >/dev/null 2>&1
then

    echo "[OK] Service account exists."

else

    echo "[INFO] Creating service account."

    gcloud iam service-accounts create \
        "${SERVICE_ACCOUNT_NAME}" \
        --project="${GCP_PROJECT}" \
        --display-name="MySQL backup service account"

    echo "[OK] Service account created."

fi

###############################################################################
# STEP 2 — Validate / create GCS bucket
###############################################################################

echo
echo "[STEP 2] Validate GCS backup bucket"

if gcloud storage buckets describe \
    "gs://${BACKUP_BUCKET}" \
    --project="${GCP_PROJECT}" \
    >/dev/null 2>&1
then

    echo "[OK] Bucket exists."

else

    echo "[INFO] Creating bucket."

    gcloud storage buckets create \
        "gs://${BACKUP_BUCKET}" \
        --project="${GCP_PROJECT}" \
        --location="${BUCKET_LOCATION}" \
        --uniform-bucket-level-access

    echo "[OK] Bucket created."

fi

###############################################################################
# STEP 3 — Configure bucket IAM
###############################################################################

echo
echo "[STEP 3] Configure bucket permissions"

source "${ROOT_DIR}/platform/lib/gcp_bucket_bind.sh"   # dbplat-gcp-sa-wait: waits for a new service account
gcp_bind_bucket_role "${BACKUP_BUCKET}" "${SERVICE_ACCOUNT_EMAIL}" "roles/storage.objectAdmin" "${GCP_PROJECT}"

echo "[OK] MySQL service account has object access."

###############################################################################
# STEP 4 — Discover existing HMAC keys
###############################################################################

echo
echo "[STEP 4] Discover existing HMAC keys"

HMAC_KEYS="$(
    gcloud storage hmac list \
        --project="${GCP_PROJECT}" \
        --format="value(accessId,state,serviceAccountEmail)" \
        2>/dev/null |
    awk -v sa="${SERVICE_ACCOUNT_EMAIL}" '$3 == sa {print $1 "\t" $2}'
)"

if [[ -z "${HMAC_KEYS}" ]]; then

    echo "[OK] No existing HMAC keys found."

else

    echo "[INFO] Existing HMAC key(s) found."

    while IFS=$'\t' read -r ACCESS_ID STATE
    do

        [[ -z "${ACCESS_ID}" ]] && continue

        echo
        echo "[INFO] HMAC key : ${ACCESS_ID}"
        echo "[INFO] State    : ${STATE}"

        case "${STATE}" in

            ACTIVE)

                echo "[INFO] Deactivating active HMAC key."

                gcloud storage hmac update \
                    "${ACCESS_ID}" \
                    --deactivate \
                    --project="${GCP_PROJECT}"

                echo "[OK] HMAC key deactivated."

                ;;

            INACTIVE)

                echo "[OK] HMAC key already inactive."

                ;;

            DELETED)

                echo "[OK] HMAC key already deleted."

                ;;

            *)

                echo "[ERROR] Unexpected HMAC state:"
                echo "        ${STATE}"
                exit 1

                ;;

        esac

    done <<< "${HMAC_KEYS}"

fi

###############################################################################
# STEP 5 — Wait for HMAC deactivation propagation
###############################################################################

echo
echo "[STEP 5] Validate HMAC deactivation"

ACTIVE_KEYS="$(
    gcloud storage hmac list \
        --project="${GCP_PROJECT}" \
        --format="value(accessId,state,serviceAccountEmail)" \
        2>/dev/null |
    awk -v sa="${SERVICE_ACCOUNT_EMAIL}" '$2 == "ACTIVE" && $3 == sa {print $1}'
)"

if [[ -n "${ACTIVE_KEYS}" ]]; then

    echo "[INFO] Active HMAC key(s) still visible:"
    echo "${ACTIVE_KEYS}"

    echo
    echo "[INFO] Waiting ${HMAC_PROPAGATION_WAIT} seconds for propagation."

    sleep "${HMAC_PROPAGATION_WAIT}"

else

    echo "[OK] No active HMAC keys remain."

fi

###############################################################################
# STEP 6 — Delete previous inactive keys
###############################################################################

echo
echo "[STEP 6] Remove previous HMAC keys"

HMAC_KEYS_TO_DELETE="$(
    gcloud storage hmac list \
        --project="${GCP_PROJECT}" \
        --format="value(accessId,state,serviceAccountEmail)" \
        2>/dev/null |
    awk -v sa="${SERVICE_ACCOUNT_EMAIL}" '$3 == sa {print $1 "\t" $2}'
)"

if [[ -z "${HMAC_KEYS_TO_DELETE}" ]]; then

    echo "[OK] No previous HMAC keys remain."

else

    while IFS=$'\t' read -r ACCESS_ID STATE
    do

        [[ -z "${ACCESS_ID}" ]] && continue

        case "${STATE}" in

            INACTIVE)

                echo "[INFO] Deleting inactive HMAC key:"
                echo "       ${ACCESS_ID}"

                gcloud storage hmac delete \
                    "${ACCESS_ID}" \
                    --project="${GCP_PROJECT}" \
                    --quiet

                echo "[OK] Deleted ${ACCESS_ID}"

                ;;

            ACTIVE)

                echo "[ERROR] HMAC key is still ACTIVE:"
                echo "        ${ACCESS_ID}"
                echo
                echo "[ERROR] Refusing to delete an ACTIVE key."
                echo "[ERROR] Deactivation has not propagated."
                exit 1

                ;;

            DELETED)

                ;;

            *)

                echo "[ERROR] Unexpected HMAC state:"
                echo "        ${ACCESS_ID} = ${STATE}"
                exit 1

                ;;

        esac

    done <<< "${HMAC_KEYS_TO_DELETE}"

fi

###############################################################################
# STEP 7 — Confirm no old key remains
###############################################################################

echo
echo "[STEP 7] Confirm HMAC key state is clean"

REMAINING_KEYS="$(
    gcloud storage hmac list \
        --project="${GCP_PROJECT}" \
        --format="value(accessId,state,serviceAccountEmail)" \
        2>/dev/null |
    awk -v sa="${SERVICE_ACCOUNT_EMAIL}" '$3 == sa {print $1 "\t" $2}'
)"

if [[ -n "${REMAINING_KEYS}" ]]; then

    echo "[ERROR] Existing HMAC key(s) remain:"
    echo "${REMAINING_KEYS}"
    exit 1

fi

echo "[OK] No existing HMAC keys remain."

###############################################################################
# STEP 8 — Create new HMAC key
###############################################################################

echo
echo "[STEP 8] Create replacement HMAC key"

HMAC_OUTPUT_FILE="$(
    mktemp
)"

cleanup() {
    rm -f "${HMAC_OUTPUT_FILE}"
}

trap cleanup EXIT

gcloud storage hmac create \
    "${SERVICE_ACCOUNT_EMAIL}" \
    --project="${GCP_PROJECT}" \
    --format=json \
    > "${HMAC_OUTPUT_FILE}"

echo "[OK] HMAC key creation command completed."

###############################################################################
# STEP 9 — Inspect response structure
###############################################################################

echo
echo "[STEP 9] Extract HMAC credentials"

HMAC_ACCESS_ID="$(
    python3 - "${HMAC_OUTPUT_FILE}" <<'PY'
import json
import sys

path = sys.argv[1]

with open(path, encoding="utf-8") as f:
    data = json.load(f)

metadata = data.get("metadata", {})

access_id = (
    metadata.get("accessId")
    or metadata.get("access_id")
    or data.get("accessId")
    or data.get("access_id")
)

if not access_id:
    raise SystemExit(
        "HMAC accessId was not found in the create response"
    )

print(access_id)
PY
)"

HMAC_SECRET="$(
    python3 - "${HMAC_OUTPUT_FILE}" <<'PY'
import json
import sys

path = sys.argv[1]

with open(path, encoding="utf-8") as f:
    data = json.load(f)

secret = data.get("secret")

if not secret:
    raise SystemExit(
        "HMAC secret was not found in the create response"
    )

print(secret)
PY
)"

if [[ -z "${HMAC_ACCESS_ID}" ]]; then

    echo "[ERROR] HMAC access ID is empty."
    echo "[ERROR] HMAC creation response was:"
    cat "${HMAC_OUTPUT_FILE}"
    exit 1

fi

if [[ -z "${HMAC_SECRET}" ]]; then

    echo "[ERROR] HMAC secret is empty."
    echo
    echo "[ERROR] The HMAC key may exist but its secret was not captured."
    echo "[ERROR] DO NOT create another key manually."
    exit 1

fi

echo "[OK] HMAC access ID captured."
echo "[OK] HMAC secret captured."

###############################################################################
# STEP 10 — Validate newly created key
###############################################################################

echo
echo "[STEP 10] Validate new HMAC key"

KEY_STATE="$(
    gcloud storage hmac describe \
        "${HMAC_ACCESS_ID}" \
        --project="${GCP_PROJECT}" \
        --format="value(state)"
)"

if [[ "${KEY_STATE}" != "ACTIVE" ]]; then

    echo "[ERROR] New HMAC key is not ACTIVE."
    echo "[ERROR] State: ${KEY_STATE}"
    exit 1

fi

echo "[OK] New HMAC key is ACTIVE."

###############################################################################
# STEP 11 — Persist runtime credentials
###############################################################################

echo
echo "[STEP 11] Persist MySQL GCP configuration"

mkdir -p "$(dirname "${SECRETS_ENV}")"

touch "${SECRETS_ENV}"

chmod 600 "${SECRETS_ENV}"

python3 - \
    "${SECRETS_ENV}" \
    "${BACKUP_BUCKET}" \
    "${SERVICE_ACCOUNT_NAME}" \
    "${HMAC_ACCESS_ID}" \
    "${HMAC_SECRET}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])

updates = {
    "MYSQL_GCP_BACKUP_BUCKET": sys.argv[2],
    "MYSQL_GCP_BACKUP_SERVICE_ACCOUNT": sys.argv[3],
    "MYSQL_GCP_HMAC_ACCESS_ID": sys.argv[4],
    "MYSQL_GCP_HMAC_SECRET": sys.argv[5],
}

lines = path.read_text().splitlines() if path.exists() else []

output = []
seen = set()

for line in lines:

    if "=" in line and not line.lstrip().startswith("#"):

        key = line.split("=", 1)[0]

        if key in updates:

            output.append(
                f"{key}={updates[key]}"
            )

            seen.add(key)
            continue

    output.append(line)

for key, value in updates.items():

    if key not in seen:

        output.append(
            f"{key}={value}"
        )

path.write_text(
    "\n".join(output) + "\n",
    encoding="utf-8"
)

PY

chmod 600 "${SECRETS_ENV}"

echo "[OK] Runtime configuration persisted."

###############################################################################
# STEP 12 — Validate persisted configuration
###############################################################################

echo
echo "[STEP 12] Validate persisted configuration"

PERSISTED_BUCKET="$(
    grep '^MYSQL_GCP_BACKUP_BUCKET=' \
        "${SECRETS_ENV}" |
    cut -d= -f2-
)"

PERSISTED_SERVICE_ACCOUNT="$(
    grep '^MYSQL_GCP_BACKUP_SERVICE_ACCOUNT=' \
        "${SECRETS_ENV}" |
    cut -d= -f2-
)"

PERSISTED_ACCESS_ID="$(
    grep '^MYSQL_GCP_HMAC_ACCESS_ID=' \
        "${SECRETS_ENV}" |
    cut -d= -f2-
)"

PERSISTED_SECRET="$(
    grep '^MYSQL_GCP_HMAC_SECRET=' \
        "${SECRETS_ENV}" |
    cut -d= -f2-
)"

if [[ "${PERSISTED_BUCKET}" != "${BACKUP_BUCKET}" ]]; then
    echo "[ERROR] Persisted bucket does not match."
    exit 1
fi

if [[ "${PERSISTED_SERVICE_ACCOUNT}" != "${SERVICE_ACCOUNT_NAME}" ]]; then
    echo "[ERROR] Persisted service account does not match."
    exit 1
fi

if [[ "${PERSISTED_ACCESS_ID}" != "${HMAC_ACCESS_ID}" ]]; then
    echo "[ERROR] Persisted HMAC access ID does not match."
    exit 1
fi

if [[ "${PERSISTED_SECRET}" != "${HMAC_SECRET}" ]]; then
    echo "[ERROR] Persisted HMAC secret does not match."
    exit 1
fi

echo "[OK] Persisted configuration validated."

###############################################################################
# STEP 13 — Final bucket validation
###############################################################################

echo
echo "[STEP 13] Validate GCS bucket"

gcloud storage buckets describe \
    "gs://${BACKUP_BUCKET}" \
    --project="${GCP_PROJECT}" \
    >/dev/null

echo "[OK] GCS bucket exists."

###############################################################################
# STEP 14 — Final HMAC validation
###############################################################################

echo
echo "[STEP 14] Validate final HMAC state"

FINAL_KEY_STATE="$(
    gcloud storage hmac describe \
        "${HMAC_ACCESS_ID}" \
        --project="${GCP_PROJECT}" \
        --format="value(state)"
)"

if [[ "${FINAL_KEY_STATE}" != "ACTIVE" ]]; then

    echo "[ERROR] Final HMAC state is not ACTIVE."
    echo "[ERROR] State: ${FINAL_KEY_STATE}"
    exit 1

fi

echo "[OK] Final HMAC key is ACTIVE."

###############################################################################
# Summary
###############################################################################

echo
echo "=================================================="
echo " MYSQL GCP BACKUP STORAGE READY"
echo "=================================================="
echo
echo "[OK] Project         : ${GCP_PROJECT}"
echo "[OK] Service account : ${SERVICE_ACCOUNT_EMAIL}"
echo "[OK] Bucket          : ${BACKUP_BUCKET}"
echo "[OK] Endpoint        : https://storage.googleapis.com"
echo "[OK] HMAC access ID  : ${HMAC_ACCESS_ID}"
echo
echo "[OK] Credentials persisted to:"
echo "     ${SECRETS_ENV}"
echo
echo "=================================================="
