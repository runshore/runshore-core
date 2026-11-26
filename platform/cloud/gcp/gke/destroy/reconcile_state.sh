#!/usr/bin/env bash
###############################################################################
# reconcile_state.sh -- make GCP Terraform state match what really exists.
# Called at the end of destroy_gke.sh; safe to run on its own at any time.
#   For every item in state: ask GCP whether it still exists.
#     exists            -> kept
#     GCP says not found -> removed from STATE (nothing in the cloud is touched)
#     can't tell        -> kept (never guesses)
###############################################################################
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$(cd "${SCRIPT_DIR}/../terraform/live/dev" && pwd)"
PROJECT="${GCP_PROJECT_ID:-$(gcloud config get-value project 2>/dev/null)}"
[[ -n "${PROJECT}" && "${PROJECT}" != "(unset)" ]] || { echo "[WARN] no GCP project -- state left as is"; exit 0; }
export TF_VAR_project_id="${PROJECT}" CLOUDSDK_CORE_DISABLE_PROMPTS=1
[[ -d "${TF_DIR}/.terraform" ]] || terraform -chdir="${TF_DIR}" init -input=false >/dev/null 2>&1 || { echo "[WARN] terraform init failed -- state left as is"; exit 0; }
STATE="$(terraform -chdir="${TF_DIR}" state list 2>/dev/null)" || { echo "[WARN] cannot read Terraform state -- left as is"; exit 0; }
if [[ -z "${STATE}" ]]; then echo "[OK] Terraform state is empty"; exit 0; fi
ERR="$(mktemp)"; trap 'rm -f "${ERR}"' EXIT
attr() { terraform -chdir="${TF_DIR}" state show -no-color "$1" 2>/dev/null | sed -n "s/^[[:space:]]*$2[[:space:]]*=[[:space:]]*\"\(.*\)\"[[:space:]]*$/\1/p" | head -1; }
probe() {  # probe gcloud-args... -> exists | gone | unknown
    if gcloud "$@" --project "${PROJECT}" >/dev/null 2>"${ERR}"; then echo exists
    elif grep -qiE 'not found|was not found|404|does not exist' "${ERR}"; then echo gone
    else echo unknown; fi
}
while read -r addr; do
    [[ -n "${addr}" ]] || continue
    case "${addr}" in
        google_container_cluster.*)
            n="$(attr "${addr}" name)"; loc="$(attr "${addr}" location)"
            st="$(probe container clusters describe "${n}" --location "${loc}")" ;;
        google_container_node_pool.*)
            c="$(attr "${addr}" cluster)"; c="${c##*/}"; loc="$(attr "${addr}" location)"; n="$(attr "${addr}" name)"
            st="$(probe container clusters describe "${c}" --location "${loc}")"
            [[ "${st}" == exists ]] && st="$(probe container node-pools describe "${n}" --cluster "${c}" --location "${loc}")" ;;
        google_compute_subnetwork.*)
            n="$(attr "${addr}" name)"; r="$(attr "${addr}" region)"
            st="$(probe compute networks subnets describe "${n}" --region "${r}")" ;;
        google_compute_network.*)
            n="$(attr "${addr}" name)"
            st="$(probe compute networks describe "${n}")" ;;
        *)  echo "[KEEP] ${addr} (type not checked here)"; continue ;;
    esac
    case "${st}" in
        exists) echo "[KEEP] ${addr} still exists in GCP" ;;
        gone)   terraform -chdir="${TF_DIR}" state rm "${addr}" >/dev/null 2>&1 \
                    && echo "[OK]   ${addr} no longer exists in GCP -- removed from state" \
                    || echo "[WARN] ${addr}: state rm failed" ;;
        *)      echo "[KEEP] ${addr} (could not ask GCP: $(grep -v '^$' "${ERR}" | head -1))" ;;
    esac
done <<<"${STATE}"
LEFT="$(terraform -chdir="${TF_DIR}" state list 2>/dev/null)"
if [[ -z "${LEFT}" ]]; then echo "[OK] Terraform state is empty"
else echo "[INFO] Terraform state still lists (these exist or could not be checked):"; sed 's/^/  /' <<<"${LEFT}"; fi
exit 0
