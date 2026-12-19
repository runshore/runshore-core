#!/usr/bin/env bash
###############################################################################
# platform/lib/cloud_region.sh -- the region each cloud uses (sourced)
#
#   source platform/lib/cloud_region.sh <aws|azure|gcp> <deploy|destroy|validate> [action]
#
# One setting per cloud, set in setup and ADMIN (shared/secrets/runtime/secrets.env):
#   AWS_REGION      (default eu-west-2)    -> AWS_REGION, AWS_DEFAULT_REGION, TF_VAR_region
#   AZURE_LOCATION  (default uksouth)      -> AZURE_LOCATION, TF_VAR_location
#   GCP_REGION      (default europe-west2) -> GCP_REGION, TF_VAR_region
# Exported for everything the orchestrator runs: Terraform, backup storage,
# the CPU quota check, destroy and the clean-check.
#
# Safety: the region a cloud was deployed in is remembered
# (runtime/state/cloud-region-<cloud>; before this existed everything used the
# defaults above). If ADMIN now says another region while the platform still
# exists in the old one:
#   - DEPLOY of the cluster is refused (it would start a second cluster and
#     leave the first billing): "DESTROY first";
#   - DESTROY / VALIDATE / database actions keep using the deployed region.
# When nothing is left in the old region, ADMIN's region simply applies.
###############################################################################

_cr_cloud="${1:-}"
_cr_mode="${2:-}"
_cr_action="${3:-}"
_cr_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
_cr_store="${DBPLAT_SECRETS_FILE:-${_cr_root}/shared/secrets/runtime/secrets.env}"
_cr_marker="${_cr_root}/runtime/state/cloud-region-${_cr_cloud}"

_cr_admin() {  # value of KEY in the ADMIN store (empty if missing)
    [[ -f "${_cr_store}" ]] || return 0
    sed -n "s/^$1=//p" "${_cr_store}" | tail -1 | sed "s/^[\"']//; s/[\"']\$//"
}

# does the platform cluster still exist in region $1?  0 yes / 1 no / 2 unknown
_cr_exists_in() {
    local r="$1" out
    case "${_cr_cloud}" in
        aws)
            command -v aws >/dev/null 2>&1 || return 2
            aws sts get-caller-identity >/dev/null 2>&1 || return 2
            aws eks describe-cluster --region "${r}" --name "${DBPLAT_EKS_CLUSTER:-database-assessment-platform-eks}" >/dev/null 2>&1 ;;
        azure)
            command -v az >/dev/null 2>&1 || return 2
            az account show >/dev/null 2>&1 || return 2
            out="$(az group show -n "${DBPLAT_AZURE_RG:-database-assessment-platform-rg}" --query location -o tsv 2>/dev/null)" || return 1
            [[ "${out}" == "${r}" ]] ;;
        gcp)
            command -v gcloud >/dev/null 2>&1 || return 2
            [[ -n "$(gcloud config get-value account 2>/dev/null)" ]] || return 2
            gcloud container clusters describe "${DBPLAT_GKE_CLUSTER:-database-assessment-platform-gke}" --region "${r}" >/dev/null 2>&1 ;;
    esac
}

case "${_cr_cloud}" in
    aws)   _cr_key=AWS_REGION;     _cr_default=eu-west-2;    _cr_valid='^[a-z]{2}(-gov)?-[a-z]+-[0-9]$' ;;
    azure) _cr_key=AZURE_LOCATION; _cr_default=uksouth;      _cr_valid='^[a-z][a-z0-9]{2,30}$' ;;
    gcp)   _cr_key=GCP_REGION;     _cr_default=europe-west2; _cr_valid='^[a-z]+-[a-z]+[0-9]{1,2}$' ;;
    *)     echo "[ERROR] cloud_region.sh: unknown cloud '${_cr_cloud}'"; return 1 2>/dev/null || exit 1 ;;
esac

_cr_wanted="$(_cr_admin "${_cr_key}")"; _cr_src="ADMIN"
if [[ -z "${_cr_wanted}" ]]; then _cr_wanted="${!_cr_key:-}"; _cr_src="environment"; fi
if [[ -z "${_cr_wanted}" && "${_cr_cloud}" == aws ]] && command -v aws >/dev/null 2>&1; then
    _cr_wanted="$(aws configure get region 2>/dev/null || true)"; _cr_src="aws CLI profile"
fi
if [[ -z "${_cr_wanted}" ]]; then _cr_wanted="${_cr_default}"; _cr_src="default"; fi
if ! [[ "${_cr_wanted}" =~ ${_cr_valid} ]]; then
    echo "[ERROR] ${_cr_key}='${_cr_wanted}' (${_cr_src}) is not a valid ${_cr_cloud} region -- fix it in ADMIN"
    return 1 2>/dev/null || exit 1
fi

_cr_deployed="$(cat "${_cr_marker}" 2>/dev/null || true)"
_cr_deployed="${_cr_deployed:-${_cr_default}}"
_cr_region="${_cr_wanted}"
_cr_infra=0
case "${_cr_mode}:${_cr_action}" in deploy:kubernetes|deploy:infrastructure|deploy:all|deploy:full) _cr_infra=1 ;; esac

if [[ "${_cr_deployed}" != "${_cr_wanted}" ]]; then
    _cr_rc=0; _cr_exists_in "${_cr_deployed}" || _cr_rc=$?
    if [[ ${_cr_rc} -eq 0 ]]; then
        if [[ ${_cr_infra} -eq 1 ]]; then
            echo "[ERROR] The ${_cr_cloud} platform is still deployed in ${_cr_deployed}, but ${_cr_key} is now ${_cr_wanted}."
            echo "        Deploying would start a second cluster and leave the first one billing."
            echo "        DESTROY first (it cleans up ${_cr_deployed}), then DEPLOY -- or set ${_cr_key} back to ${_cr_deployed} in ADMIN."
            return 1 2>/dev/null || exit 1
        fi
        _cr_region="${_cr_deployed}"
        echo "[INFO] ${_cr_cloud} platform is deployed in ${_cr_deployed} -- using it (ADMIN says ${_cr_wanted}; it applies after DESTROY)"
    elif [[ ${_cr_rc} -eq 1 ]]; then
        rm -f "${_cr_marker}"   # nothing left in the old region
    else
        echo "[WARN] could not check whether the ${_cr_cloud} platform still exists in ${_cr_deployed} (CLI not logged in) -- using ${_cr_wanted}"
    fi
fi

if [[ ${_cr_infra} -eq 1 ]]; then
    mkdir -p "$(dirname "${_cr_marker}")" && printf '%s\n' "${_cr_region}" > "${_cr_marker}"
fi

case "${_cr_cloud}" in
    aws)   export AWS_REGION="${_cr_region}" AWS_DEFAULT_REGION="${_cr_region}" TF_VAR_region="${_cr_region}" ;;
    azure) export AZURE_LOCATION="${_cr_region}" TF_VAR_location="${_cr_region}" ;;
    gcp)   export GCP_REGION="${_cr_region}" TF_VAR_region="${_cr_region}" ;;
esac
echo "[INFO] Region (${_cr_cloud}): ${_cr_region}$([[ "${_cr_region}" == "${_cr_wanted}" ]] && echo " (${_cr_src})")"
unset -f _cr_admin _cr_exists_in
unset _cr_root _cr_store _cr_marker _cr_cloud _cr_mode _cr_action _cr_key _cr_default _cr_valid _cr_wanted _cr_src _cr_deployed _cr_region _cr_infra _cr_rc
