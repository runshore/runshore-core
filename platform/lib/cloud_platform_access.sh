#!/usr/bin/env bash
###############################################################################
# platform/lib/cloud_platform_access.sh <aws|azure|gcp> [--create] [--no-context] | --state-json
# Lets ANY machine (your Mac, the Linux test machine, a client's laptop) manage
# the same cloud cluster:
#   1. Terraform state lives in the cloud account, not in one machine's folder:
#        AWS   S3 bucket        dbplat-tfstate-<account>-<region>
#        Azure storage account  dbplattf<hash>  (resource group dbplat-tfstate-rg)
#        GCP   GCS bucket       dbplat-tfstate-<project>
#      tagged keep=true (the destroy purge never removes it; costs ~nothing).
#      --create (DEPLOY) creates it when missing; otherwise it is only used if
#      it exists. A local state with resources is moved up once; if both the
#      local and the cloud state hold resources it stops (never guesses).
#   2. kubectl is connected to the platform cluster when it exists.
#   --state-json prints the current Terraform state (cloud or local) and exits.
# Never prints keys or secrets.
###############################################################################
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cloud="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')"; shift || true
CREATE=0; CONTEXT=1; STATE_JSON=0
for a in "$@"; do
    case "${a}" in --create) CREATE=1 ;; --no-context) CONTEXT=0 ;; --state-json) STATE_JSON=1; CONTEXT=0 ;; esac
done
[[ "${cloud}" == "--state-json" ]] && { echo "usage: cloud_platform_access.sh <aws|azure|gcp> --state-json"; exit 2; }
say() { [[ ${STATE_JSON} -eq 1 ]] || printf '%s\n' "$*"; }
admin() { local f="${ROOT}/shared/secrets/runtime/secrets.env"; [[ -f "${f}" ]] && sed -n "s/^$1=//p" "${f}" | tail -1 | sed "s/^[\"']//; s/[\"']\$//"; }
count_res() {  # managed resources with instances in a state file
    [[ -s "$1" ]] || { echo 0; return; }
    python3 -c 'import json,sys
try:
    d=json.load(open(sys.argv[1])); print(sum(1 for r in d.get("resources",[]) if r.get("mode")=="managed" and r.get("instances")))
except Exception: print(0)' "$1"
}

case "${cloud}" in
    aws)   TF_DIR="${ROOT}/platform/cloud/aws/eks/terraform/live/dev";   CLUSTER="database-assessment-platform-eks" ;;
    azure) TF_DIR="${ROOT}/platform/cloud/azure/aks/terraform/live/dev"; CLUSTER="database-assessment-platform-aks"; RG="database-assessment-platform-rg" ;;
    gcp)   TF_DIR="${ROOT}/platform/cloud/gcp/gke/terraform/live/dev";   CLUSTER="database-assessment-platform-gke" ;;
    *) echo "usage: cloud_platform_access.sh <aws|azure|gcp> [--create] [--no-context] | --state-json"; exit 2 ;;
esac
OVR="${TF_DIR}/backend_override.tf"
LOCAL="${TF_DIR}/terraform.tfstate"
REMOTE_TMP="$(mktemp)"; trap 'rm -f "${REMOTE_TMP}"' EXIT

# ---- names, existence, creation, reading the cloud state ---------------------
store=""; backend=""
case "${cloud}" in
aws)
    command -v aws >/dev/null 2>&1 || exit 0
    acct="$(aws sts get-caller-identity --query Account --output text 2>/dev/null)" || acct=""
    [[ -n "${acct}" ]] || { say "[INFO] AWS not logged in -- Terraform state stays on this machine"; exit 0; }
    REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-$(aws configure get region 2>/dev/null)}}"; REGION="${REGION:-$(admin AWS_REGION)}"; REGION="${REGION:-eu-west-2}"
    B="dbplat-tfstate-${acct}-${REGION}"; KEY="eks/dev/terraform.tfstate"
    exists() { aws s3api head-bucket --bucket "${B}" >/dev/null 2>&1; }
    create() {
        if [[ "${REGION}" == us-east-1 ]]; then aws s3api create-bucket --bucket "${B}" --region "${REGION}" >/dev/null
        else aws s3api create-bucket --bucket "${B}" --region "${REGION}" --create-bucket-configuration LocationConstraint="${REGION}" >/dev/null; fi || return 1
        aws s3api put-public-access-block --bucket "${B}" --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true >/dev/null 2>&1
        aws s3api put-bucket-versioning --bucket "${B}" --versioning-configuration Status=Enabled >/dev/null 2>&1
        aws s3api put-bucket-tagging --bucket "${B}" --tagging 'TagSet=[{Key=keep,Value=true},{Key=purpose,Value=dbplat-terraform-state}]' >/dev/null 2>&1
        return 0
    }
    read_remote() { aws s3 cp "s3://${B}/${KEY}" "${REMOTE_TMP}" --region "${REGION}" >/dev/null 2>&1 || : > "${REMOTE_TMP}"; }
    store="S3 bucket ${B}"
    backend="terraform {
  backend \"s3\" {
    bucket       = \"${B}\"
    key          = \"${KEY}\"
    region       = \"${REGION}\"
    encrypt      = true
    use_lockfile = true
  }
}"
    ;;
gcp)
    command -v gcloud >/dev/null 2>&1 || exit 0
    # same as gke/.../setup_terraform_env.sh: Terraform uses the gcloud login, never a stale key/token
    unset GOOGLE_APPLICATION_CREDENTIALS GOOGLE_CREDENTIALS GOOGLE_OAUTH_ACCESS_TOKEN
    P="$(gcloud config get-value project 2>/dev/null)"; [[ "${P}" == "(unset)" ]] && P=""; P="${P:-$(admin GCP_PROJECT)}"
    [[ -n "${P}" && -n "$(gcloud config get-value account 2>/dev/null)" ]] || { say "[INFO] gcloud not logged in -- Terraform state stays on this machine"; exit 0; }
    REGION="${GCP_REGION:-europe-west2}"
    B="dbplat-tfstate-${P}"; PREFIX="gke/dev"
    exists() { gcloud storage buckets describe "gs://${B}" --project "${P}" >/dev/null 2>&1; }
    create() {
        gcloud storage buckets create "gs://${B}" --project "${P}" --location "${REGION}" --uniform-bucket-level-access --public-access-prevention >/dev/null 2>&1 || return 1
        gcloud storage buckets update "gs://${B}" --versioning --update-labels=keep=true,purpose=dbplat-terraform-state >/dev/null 2>&1
        return 0
    }
    read_remote() { gcloud storage cat "gs://${B}/${PREFIX}/default.tfstate" > "${REMOTE_TMP}" 2>/dev/null || : > "${REMOTE_TMP}"; }
    store="GCS bucket ${B}"
    backend="terraform {
  backend \"gcs\" {
    bucket = \"${B}\"
    prefix = \"${PREFIX}\"
  }
}"
    ;;
azure)
    command -v az >/dev/null 2>&1 || exit 0
    # same as aks/.../setup_terraform_env.sh: Terraform uses the Azure CLI login, never an old
    # service principal from the environment (a deleted tenant gives AADSTS90002)
    unset ARM_TENANT_ID ARM_CLIENT_ID ARM_CLIENT_SECRET ARM_SUBSCRIPTION_ID ARM_CLIENT_CERTIFICATE \
          ARM_CLIENT_CERTIFICATE_PATH ARM_CLIENT_CERTIFICATE_PASSWORD ARM_USE_MSI ARM_USE_OIDC \
          ARM_OIDC_TOKEN ARM_OIDC_TOKEN_FILE_PATH ARM_FEDERATED_TOKEN_FILE ARM_CLIENT_ASSERTION \
          ARM_CLIENT_ASSERTION_FILE
    export ARM_USE_CLI=true
    SUB="$(az account show --query id -o tsv 2>/dev/null)" || SUB=""
    [[ -n "${SUB}" ]] || { say "[INFO] Azure not logged in -- Terraform state stays on this machine"; exit 0; }
    LOC="${AZURE_LOCATION:-uksouth}"; SRG="dbplat-tfstate-rg"; CONT="tfstate"; KEY="aks/dev/terraform.tfstate"
    SA="dbplattf$(printf '%s' "${SUB}" | shasum -a 256 2>/dev/null | cut -c1-14)"
    [[ "${SA}" == dbplattf ]] && SA="dbplattf$(printf '%s' "${SUB}" | sha256sum | cut -c1-14)"
    exists() { az storage account show -g "${SRG}" -n "${SA}" >/dev/null 2>&1; }
    akey() { az storage account keys list -g "${SRG}" -n "${SA}" --query '[0].value' -o tsv 2>/dev/null; }
    create() {
        az group create -n "${SRG}" -l "${LOC}" --tags keep=true purpose=dbplat-terraform-state >/dev/null 2>&1 || return 1
        az storage account create -g "${SRG}" -n "${SA}" -l "${LOC}" --sku Standard_LRS --kind StorageV2 \
            --min-tls-version TLS1_2 --allow-blob-public-access false --tags keep=true >/dev/null 2>&1 || return 1
        az storage container create --name "${CONT}" --account-name "${SA}" --account-key "$(akey)" >/dev/null 2>&1 || return 1
        az storage account blob-service-properties update -g "${SRG}" --account-name "${SA}" --enable-versioning true >/dev/null 2>&1
        return 0
    }
    read_remote() {
        az storage blob download --account-name "${SA}" --account-key "$(akey)" -c "${CONT}" -n "${KEY}" -f "${REMOTE_TMP}" --no-progress >/dev/null 2>&1 || : > "${REMOTE_TMP}"
    }
    store="Azure storage account ${SA} (resource group ${SRG})"
    backend="terraform {
  backend \"azurerm\" {
    resource_group_name  = \"${SRG}\"
    storage_account_name = \"${SA}\"
    container_name       = \"${CONT}\"
    key                  = \"${KEY}\"
    subscription_id      = \"${SUB}\"
  }
}"
    ;;
esac

# terraform init: a state store created seconds ago is often not usable yet
# (new Azure storage account / bucket), so try 3 times, 10s apart; if it still
# fails, show Terraform's own last lines instead of hiding them.
tf_init() {   # tf_init <label> <extra init args...>
    local label="$1"; shift
    local out n; out="$(mktemp)"
    for n in 1 2 3; do
        terraform -chdir="${TF_DIR}" init -input=false -no-color "$@" >"${out}" 2>&1 && { rm -f "${out}"; return 0; }
        [[ ${n} -lt 3 ]] && sleep "${TF_INIT_WAIT:-10}"
    done
    say "[ERROR] ${label} failed in ${TF_DIR#${ROOT}/} -- Terraform said:"
    grep -v '^[[:space:]]*$' "${out}" | tail -15 | sed 's/^/        /' >&2
    rm -f "${out}"
    return 1
}

# ---- Terraform state in the cloud --------------------------------------------
use_remote=0
if exists; then
    use_remote=1
elif [[ ${CREATE} -eq 1 ]]; then
    say "[INFO] creating the Terraform state store: ${store}"
    if create && exists; then use_remote=1; say "[OK] created ${store} (keep=true, private, versioned)"
    else say "[ERROR] could not create ${store} -- check the cloud permissions"; exit 1; fi
fi

if [[ ${use_remote} -eq 0 ]]; then
    [[ -f "${OVR}" ]] && { rm -f "${OVR}"; say "[INFO] ${store} not found -- Terraform state back on this machine"; }
    if [[ ${STATE_JSON} -eq 1 ]]; then [[ -s "${LOCAL}" ]] && cat "${LOCAL}"; exit 0; fi
    say "[INFO] no Terraform state store yet -- the next DEPLOY creates ${store}"
else
    command -v terraform >/dev/null 2>&1 || { say "[ERROR] terraform is not installed"; exit 1; }
    want="# Generated by platform/lib/cloud_platform_access.sh -- Terraform state in your cloud account (not in git).
${backend}"
    [[ -f "${OVR}" && "$(cat "${OVR}")" == "${want}" ]] || printf '%s\n' "${want}" > "${OVR}"
    read_remote
    lr="$(count_res "${LOCAL}")"; rr="$(count_res "${REMOTE_TMP}")"
    ts="$(date +%Y%m%d-%H%M%S)"
    if [[ "${lr}" -gt 0 && "${rr}" -gt 0 ]]; then
        say "[ERROR] two Terraform states: this machine (${lr} resources) and ${store} (${rr} resources)."
        say "        Not guessing which is right. Keep the cloud one: mv \"${LOCAL}\" \"${LOCAL}.old\" and run again."
        exit 1
    elif [[ "${lr}" -gt 0 ]]; then
        say "[INFO] moving this machine's Terraform state (${lr} resources) to ${store}"
        tf_init "terraform init (move state)" -migrate-state -force-copy || exit 1
        mv -f "${LOCAL}" "${LOCAL}.moved-to-cloud-${ts}" 2>/dev/null; rm -f "${LOCAL}.backup"
    else
        [[ -f "${LOCAL}" ]] && mv -f "${LOCAL}" "${LOCAL}.empty-${ts}"; rm -f "${LOCAL}.backup"
        be_ok=0
        [[ -f "${TF_DIR}/.terraform/terraform.tfstate" ]] && python3 - "${TF_DIR}/.terraform/terraform.tfstate" "${cloud}" <<'PY' && be_ok=1
import json, sys
t = {"aws": "s3", "gcp": "gcs", "azure": "azurerm"}[sys.argv[2]]
sys.exit(0 if (json.load(open(sys.argv[1])).get("backend") or {}).get("type") == t else 1)
PY
        if [[ ${be_ok} -eq 0 ]] || [[ "${OVR}" -nt "${TF_DIR}/.terraform/terraform.tfstate" ]]; then
            tf_init "terraform init" -reconfigure || exit 1
        fi
    fi
    say "[OK] Terraform state: ${store}"
    if [[ ${STATE_JSON} -eq 1 ]]; then terraform -chdir="${TF_DIR}" state pull 2>/dev/null; exit 0; fi
fi

# ---- kubectl connected to the platform cluster --------------------------------
[[ ${CONTEXT} -eq 1 ]] || exit 0
command -v kubectl >/dev/null 2>&1 || exit 0
case "${cloud}" in
aws)
    if aws eks describe-cluster --name "${CLUSTER}" --region "${REGION}" >/dev/null 2>&1; then
        aws eks update-kubeconfig --name "${CLUSTER}" --region "${REGION}" >/dev/null 2>&1 \
            && say "[OK] kubectl connected to ${CLUSTER}" || say "[WARN] could not connect kubectl to ${CLUSTER}"
    fi ;;
azure)
    if az aks show -g "${RG}" -n "${CLUSTER}" >/dev/null 2>&1; then
        az aks get-credentials -g "${RG}" -n "${CLUSTER}" --overwrite-existing >/dev/null 2>&1 \
            && say "[OK] kubectl connected to ${CLUSTER}" || say "[WARN] could not connect kubectl to ${CLUSTER}"
    fi ;;
gcp)
    if gcloud container clusters describe "${CLUSTER}" --region "${REGION}" --project "${P}" >/dev/null 2>&1; then
        gcloud container clusters get-credentials "${CLUSTER}" --region "${REGION}" --project "${P}" >/dev/null 2>&1 \
            && say "[OK] kubectl connected to ${CLUSTER}" || say "[WARN] could not connect kubectl to ${CLUSTER}"
    fi ;;
esac
exit 0
