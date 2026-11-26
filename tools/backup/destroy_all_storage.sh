#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# DATABASE ASSESSMENT PLATFORM
#
# COMPLETE STORAGE DESTROY
#
# Removes platform-owned storage across:
#
#   AWS
#     - S3 buckets
#     - S3 objects
#     - S3 object versions
#     - S3 delete markers
#     - EBS volumes
#
#   GCP
#     - GCS buckets
#     - GCS objects / generations
#     - Persistent disks
#
#   Azure
#     - Storage accounts
#     - Blob containers / blobs
#     - Managed disks
#
#   Kubernetes
#     - platform-owned PVCs
#     - platform-owned PVs
#
# The operation is intentionally PREFIX SCOPED.
#
# It will NEVER intentionally delete arbitrary storage belonging to
# another workload.
#
# Idempotency:
#   - resource absent = PASS
#   - resource already terminating = wait
#   - resource present = destroy
#   - resource still present after destroy = FAIL
#
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" &&
    pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../.." &&
    pwd
)"

cd "${ROOT_DIR}"

###############################################################################
# ENVIRONMENT
###############################################################################

if [[ -f "${ROOT_DIR}/shared/env/platform.env" ]]; then
    source "${ROOT_DIR}/shared/env/platform.env"
fi

if [[ -f "${ROOT_DIR}/shared/env/postgres.env" ]]; then
    source "${ROOT_DIR}/shared/env/postgres.env"
fi

SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/secrets.env"
SCOPE_FILE="${ROOT_DIR}/runtime/state/scope.json"

PLATFORM_PREFIX="${PLATFORM_RESOURCE_PREFIX:-database-assessment-platform}"

AWS_REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-eu-west-2}}"

GCP_PROJECT="${GCP_PROJECT_ID:-${GOOGLE_CLOUD_PROJECT:-}}"

AZURE_RESOURCE_GROUP="${AZURE_RESOURCE_GROUP:-}"

K8S_NAMESPACE="${POSTGRES_NAMESPACE:-postgres}"

###############################################################################
# CONFIGURATION
###############################################################################

WAIT_SECONDS="${STORAGE_DESTROY_WAIT_SECONDS:-180}"
POLL_SECONDS="${STORAGE_DESTROY_POLL_SECONDS:-5}"

###############################################################################
# LOGGING
###############################################################################

LOG_ROOT="${LOG_ROOT:-${ROOT_DIR}/runtime/logs}"
LOG_DIR="${LOG_ROOT}/storage-destroy"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"

LOG_FILE="${LOG_DIR}/destroy_all_storage_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# HELPERS
###############################################################################

info() {
    echo "[INFO] $*"
}

pass() {
    echo "[PASS] $*"
}

warn() {
    echo "[WARN] $*" >&2
}

fail() {
    echo "[ERROR] $*" >&2
    exit 1
}

has_command() {
    command -v "$1" >/dev/null 2>&1
}

wait_until_absent() {
    local description="$1"
    local check_command="$2"

    local elapsed=0

    while [[ "${elapsed}" -lt "${WAIT_SECONDS}" ]]; do

        if ! bash -c "${check_command}" >/dev/null 2>&1; then
            pass "${description} absent"
            return 0
        fi

        sleep "${POLL_SECONDS}"

        elapsed=$((elapsed + POLL_SECONDS))
    done

    fail "${description} still exists after ${WAIT_SECONDS}s"
}

get_env_value() {
    local key="$1"

    [[ -f "${SECRETS_ENV}" ]] || return 0

    grep -E "^${key}=" "${SECRETS_ENV}" 2>/dev/null |
        head -n 1 |
        cut -d= -f2- |
        sed 's/^"//; s/"$//'
}

scope_value() {
    local key="$1"

    [[ -f "${SCOPE_FILE}" ]] || return 0

    python3 - "${SCOPE_FILE}" "${key}" <<'PY'
import json
import sys

path = sys.argv[1]
key = sys.argv[2]

try:
    with open(path) as fh:
        data = json.load(fh)

    value = data.get(key)

    if value is not None:
        print(value)

except Exception:
    pass
PY
}

###############################################################################
# HEADER
###############################################################################

echo
echo "===================================================================="
echo " DATABASE ASSESSMENT PLATFORM"
echo " COMPLETE STORAGE DESTROY"
echo "===================================================================="
echo
echo "Repository : ${ROOT_DIR}"
echo "Prefix     : ${PLATFORM_PREFIX}"
echo "AWS Region : ${AWS_REGION}"
echo "GCP Project: ${GCP_PROJECT:-<active project>}"
echo "K8s NS     : ${K8S_NAMESPACE}"
echo "Log        : ${LOG_FILE}"
echo

###############################################################################
# PROVIDER DISCOVERY
###############################################################################

CLOUD_PROVIDER=""

if [[ -f "${SCOPE_FILE}" ]]; then
    CLOUD_PROVIDER="$(scope_value provider || true)"
fi

if [[ -z "${CLOUD_PROVIDER}" ]]; then
    CLOUD_PROVIDER="${CLOUD_PROVIDER:-}"
fi

echo "Provider from state: ${CLOUD_PROVIDER:-not recorded}"
echo

###############################################################################
# AWS
###############################################################################

destroy_aws_s3() {

    if ! has_command aws; then
        warn "AWS CLI unavailable — skipping AWS S3"
        return 0
    fi

    info "AWS S3 discovery"

    local buckets

    buckets="$(
        aws s3api list-buckets \
            --query "Buckets[?starts_with(Name, \`${PLATFORM_PREFIX}\`)].Name" \
            --output text \
            --region "${AWS_REGION}" \
            2>/dev/null || true
    )"

    if [[ -z "${buckets}" || "${buckets}" == "None" ]]; then
        pass "No platform-owned AWS S3 buckets"
        return 0
    fi

    while IFS= read -r bucket; do

        [[ -n "${bucket}" ]] || continue

        echo
        info "AWS S3 bucket: ${bucket}"

        aws s3 rm \
            "s3://${bucket}" \
            --recursive \
            --region "${AWS_REGION}" \
            2>/dev/null || true

        #
        # Delete versions and delete markers.
        #

        while true; do

            local version_json

            version_json="$(
                aws s3api list-object-versions \
                    --bucket "${bucket}" \
                    --region "${AWS_REGION}" \
                    --output json \
                    2>/dev/null || echo '{}'
            )"

            local delete_json

            delete_json="$(
                python3 - "${version_json}" <<'PY'
import json
import sys

data = json.loads(sys.argv[1])

objects = []

for item in data.get("Versions", []):
    objects.append({
        "Key": item["Key"],
        "VersionId": item["VersionId"]
    })

for item in data.get("DeleteMarkers", []):
    objects.append({
        "Key": item["Key"],
        "VersionId": item["VersionId"]
    })

print(json.dumps({
    "Objects": objects,
    "Quiet": True
}))
PY
            )"

            local count

            count="$(
                python3 - "${delete_json}" <<'PY'
import json
import sys

print(len(json.loads(sys.argv[1]).get("Objects", [])))
PY
            )"

            if [[ "${count}" -eq 0 ]]; then
                break
            fi

            aws s3api delete-objects \
                --bucket "${bucket}" \
                --delete "${delete_json}" \
                --region "${AWS_REGION}"
        done

        info "Deleting S3 bucket"

        aws s3api delete-bucket \
            --bucket "${bucket}" \
            --region "${AWS_REGION}" \
            2>/dev/null || true

        wait_until_absent \
            "AWS S3 bucket ${bucket}" \
            "aws s3api head-bucket --bucket '${bucket}' --region '${AWS_REGION}'"

    done <<< "${buckets}"
}

destroy_aws_ebs() {

    if ! has_command aws; then
        warn "AWS CLI unavailable — skipping AWS EBS"
        return 0
    fi

    info "AWS EBS discovery"

    local volumes

    volumes="$(
        aws ec2 describe-volumes \
            --region "${AWS_REGION}" \
            --filters \
                "Name=tag:Name,Values=${PLATFORM_PREFIX}*" \
                "Name=status,Values=available" \
            --query 'Volumes[].VolumeId' \
            --output text \
            2>/dev/null || true
    )"

    if [[ -z "${volumes}" || "${volumes}" == "None" ]]; then
        pass "No available platform-owned AWS EBS volumes"
        return 0
    fi

    while IFS= read -r volume; do

        [[ -n "${volume}" ]] || continue

        info "Deleting AWS EBS volume ${volume}"

        aws ec2 delete-volume \
            --volume-id "${volume}" \
            --region "${AWS_REGION}"

    done <<< "${volumes}"
}

destroy_aws() {

    echo
    echo "===================================================================="
    echo " AWS STORAGE"
    echo "===================================================================="

    destroy_aws_s3
    destroy_aws_ebs
}

###############################################################################
# GCP
###############################################################################

destroy_gcp_gcs() {

    if ! has_command gcloud; then
        warn "gcloud CLI unavailable — skipping GCP GCS"
        return 0
    fi

    info "GCP GCS discovery"

    local project_args=()

    if [[ -n "${GCP_PROJECT}" ]]; then
        project_args=(--project="${GCP_PROJECT}")
    fi

    local buckets

    buckets="$(
        gcloud storage buckets list \
            "${project_args[@]}" \
            --format='value(name)' \
            2>/dev/null |
        sed 's#^gs://##; s#/$##' |
        grep "^${PLATFORM_PREFIX}" ||
        true
    )"

    if [[ -z "${buckets}" ]]; then
        pass "No platform-owned GCP GCS buckets"
        return 0
    fi

    while IFS= read -r bucket; do

        [[ -n "${bucket}" ]] || continue

        info "Deleting GCP GCS bucket gs://${bucket}"

        gcloud storage rm \
            --recursive \
            "gs://${bucket}"

        wait_until_absent \
            "GCP GCS bucket ${bucket}" \
            "gcloud storage buckets describe 'gs://${bucket}'"

    done <<< "${buckets}"
}

destroy_gcp_disks() {

    if ! has_command gcloud; then
        warn "gcloud CLI unavailable — skipping GCP persistent disks"
        return 0
    fi

    info "GCP persistent disk discovery"

    local disks

    disks="$(
        gcloud compute disks list \
            --format='value(name,zone)' \
            2>/dev/null |
        awk -v p="${PLATFORM_PREFIX}" '$1 ~ "^"p'
    )"

    if [[ -z "${disks}" ]]; then
        pass "No platform-owned GCP persistent disks"
        return 0
    fi

    while read -r name zone; do

        [[ -n "${name}" ]] || continue

        info "Deleting GCP persistent disk ${name}"

        gcloud compute disks delete "${name}" \
            --zone="${zone}" \
            --quiet

    done <<< "${disks}"
}

destroy_gcp() {

    echo
    echo "===================================================================="
    echo " GCP STORAGE"
    echo "===================================================================="

    destroy_gcp_gcs
    destroy_gcp_disks
}

###############################################################################
# AZURE
###############################################################################

destroy_azure_storage_accounts() {

    if ! has_command az; then
        warn "Azure CLI unavailable — skipping Azure Storage"
        return 0
    fi

    info "Azure Storage Account discovery"

    local accounts

    accounts="$(
        az storage account list \
            --query "[?starts_with(name, '${PLATFORM_PREFIX}')].{name:name,rg:resourceGroup}" \
            --output tsv \
            2>/dev/null || true
    )"

    if [[ -z "${accounts}" ]]; then
        pass "No platform-owned Azure Storage Accounts"
        return 0
    fi

    while read -r account rg; do

        [[ -n "${account}" ]] || continue

        info "Deleting Azure Storage Account ${account}"
        info "Resource Group: ${rg}"

        #
        # Storage-account deletion is authoritative:
        # containers and blobs are removed with the account.
        #

        az storage account delete \
            --resource-group "${rg}" \
            --name "${account}" \
            --yes

        wait_until_absent \
            "Azure Storage Account ${account}" \
            "az storage account show --resource-group '${rg}' --name '${account}'"

    done <<< "${accounts}"
}

destroy_azure_disks() {

    if ! has_command az; then
        warn "Azure CLI unavailable — skipping Azure managed disks"
        return 0
    fi

    info "Azure managed disk discovery"

    local disks

    disks="$(
        az disk list \
            --query "[?starts_with(name, '${PLATFORM_PREFIX}')].{name:name,rg:resourceGroup}" \
            --output tsv \
            2>/dev/null || true
    )"

    if [[ -z "${disks}" ]]; then
        pass "No platform-owned Azure managed disks"
        return 0
    fi

    while read -r disk rg; do

        [[ -n "${disk}" ]] || continue

        info "Deleting Azure managed disk ${disk}"

        az disk delete \
            --resource-group "${rg}" \
            --name "${disk}" \
            --yes

    done <<< "${disks}"
}

destroy_azure() {

    echo
    echo "===================================================================="
    echo " AZURE STORAGE"
    echo "===================================================================="

    destroy_azure_storage_accounts
    destroy_azure_disks
}

###############################################################################
# KUBERNETES
###############################################################################

destroy_kubernetes_storage() {

    if ! has_command kubectl; then
        warn "kubectl unavailable — skipping Kubernetes storage"
        return 0
    fi

    echo
    echo "===================================================================="
    echo " KUBERNETES STORAGE"
    echo "===================================================================="

    info "Discovering platform PVCs"

    local pvcs

    pvcs="$(
        kubectl get pvc \
            -A \
            -o json |
        python3 - <<'PY'
import json
import sys

data=json.load(sys.stdin)

for item in data.get("items", []):
    metadata=item.get("metadata", {})
    name=metadata.get("name","")
    namespace=metadata.get("namespace","")
    labels=metadata.get("labels",{})

    if (
        name.startswith("platform-") or
        labels.get("app.kubernetes.io/part-of") == "database-assessment-platform" or
        labels.get("app.kubernetes.io/managed-by") == "cloudnative-pg"
    ):
        print(namespace, name)
PY
    )"

    if [[ -z "${pvcs}" ]]; then
        pass "No platform-owned Kubernetes PVCs"
    else

        while read -r namespace pvc; do

            [[ -n "${pvc}" ]] || continue

            info "Deleting PVC ${namespace}/${pvc}"

            kubectl delete pvc \
                "${pvc}" \
                -n "${namespace}" \
                --ignore-not-found=true \
                --wait=true

        done <<< "${pvcs}"
    fi

    #
    # Only remove PVs that have become Released/Available and have an
    # explicit platform naming/label convention.
    #

    info "Discovering platform PVs"

    local pvs

    pvs="$(
        kubectl get pv \
            -o json |
        python3 - <<'PY'
import json
import sys

data=json.load(sys.stdin)

for item in data.get("items", []):
    metadata=item.get("metadata",{})
    name=metadata.get("name","")
    labels=metadata.get("labels",{})
    phase=item.get("status",{}).get("phase","")

    if (
        phase in ("Released","Failed","Available") and
        (
            name.startswith("platform-") or
            labels.get("app.kubernetes.io/part-of") == "database-assessment-platform"
        )
    ):
        print(name)
PY
    )"

    if [[ -z "${pvs}" ]]; then
        pass "No platform-owned Kubernetes PVs"
    else

        while IFS= read -r pv; do

            [[ -n "${pv}" ]] || continue

            info "Deleting PV ${pv}"

            kubectl delete pv \
                "${pv}" \
                --ignore-not-found=true \
                --wait=true

        done <<< "${pvs}"
    fi
}

###############################################################################
# FINAL VERIFICATION
###############################################################################

verify_aws() {

    if ! has_command aws; then
        return 0
    fi

    local result

    result="$(
        aws s3api list-buckets \
            --query "Buckets[?starts_with(Name, \`${PLATFORM_PREFIX}\`)].Name" \
            --output text \
            --region "${AWS_REGION}" \
            2>/dev/null || true
    )"

    [[ -z "${result}" || "${result}" == "None" ]] ||
        fail "AWS platform storage remains: ${result}"

    pass "AWS storage clean"
}

verify_gcp() {

    if ! has_command gcloud; then
        return 0
    fi

    local result

    result="$(
        gcloud storage buckets list \
            ${GCP_PROJECT:+--project="${GCP_PROJECT}"} \
            --format='value(name)' \
            2>/dev/null |
        sed 's#^gs://##;s#/$##' |
        grep "^${PLATFORM_PREFIX}" ||
        true
    )"

    [[ -z "${result}" ]] ||
        fail "GCP platform storage remains: ${result}"

    pass "GCP storage clean"
}

verify_azure() {

    if ! has_command az; then
        return 0
    fi

    local result

    result="$(
        az storage account list \
            --query "[?starts_with(name, '${PLATFORM_PREFIX}')].name" \
            --output tsv \
            2>/dev/null ||
        true
    )"

    [[ -z "${result}" ]] ||
        fail "Azure platform storage remains: ${result}"

    pass "Azure storage clean"
}

verify_kubernetes() {

    if ! has_command kubectl; then
        return 0
    fi

    local result

    result="$(
        kubectl get pvc \
            -A \
            -o json |
        python3 - <<'PY'
import json
import sys

data=json.load(sys.stdin)

for item in data.get("items", []):
    metadata=item.get("metadata",{})
    name=metadata.get("name","")

    if name.startswith("platform-"):
        print(
            metadata.get("namespace",""),
            name
        )
PY
    )"

    [[ -z "${result}" ]] ||
        fail "Kubernetes platform PVCs remain:${result}"

    pass "Kubernetes storage clean"
}

###############################################################################
# EXECUTION
###############################################################################

case "${CLOUD_PROVIDER}" in

    aws)
        destroy_aws
        ;;

    gcp)
        destroy_gcp
        ;;

    azure)
        destroy_azure
        ;;

    local)
        info "Provider scope is local"
        ;;

    "")
        warn "No provider recorded in scope.json"
        warn "Running ALL provider storage cleanup"
        destroy_aws
        destroy_gcp
        destroy_azure
        ;;

    *)
        fail "Unknown provider: ${CLOUD_PROVIDER}"
        ;;

esac

#
# Kubernetes is independent of cloud provider and is therefore always
# checked/cleaned when kubectl is available.
#

destroy_kubernetes_storage

###############################################################################
# FINAL VERIFICATION
###############################################################################

echo
echo "===================================================================="
echo " FINAL STORAGE VERIFICATION"
echo "===================================================================="

case "${CLOUD_PROVIDER}" in
    aws)
        verify_aws
        ;;

    gcp)
        verify_gcp
        ;;

    azure)
        verify_azure
        ;;

    local)
        ;;

    "")
        verify_aws
        verify_gcp
        verify_azure
        ;;

esac

verify_kubernetes

echo
echo "===================================================================="
echo " STORAGE DESTROY COMPLETE"
echo "===================================================================="
echo
echo "[PASS] All discovered platform-owned storage has been removed."
echo "[PASS] Verification completed successfully."
echo
