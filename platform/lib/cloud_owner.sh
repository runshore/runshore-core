#!/usr/bin/env bash
###############################################################################
# platform/lib/cloud_owner.sh  -  cloud ownership guard (AWS, Azure, GCP)
#
# RunShore runs in three environments (Mac 'macos', Linux Lima 'linux-k3s',
# Windows WSL2 'wsl-k3s'). All three share ONE Terraform state per cloud, so they
# all see the same EKS / AKS / GKE cluster. This guard records which environment
# owns each cloud deployment and stops the others from deploying or destroying it.
#
# The record: runshore-owner.json next to the Terraform state, in the location
# backend_override.tf points to (written by cloud_platform_access.sh):
#   AWS    s3://<bucket>/eks/dev/runshore-owner.json
#   Azure  <storage account>/<container>/aks/dev/runshore-owner.json
#   GCP    gs://<bucket>/gke/dev/runshore-owner.json
# It holds environment, host, repo path and times. No secrets.
#
# USAGE
#   cloud_owner.sh <aws|azure|gcp> guard <deploy|destroy> <target>
#       Refuses (exit 3) if another environment owns the cloud.
#       any deploy with no owner yet -> claims ownership (the UI DEPLOY sends target
#       "kubernetes", which creates the cluster on AWS, Azure and GCP alike).
#   cloud_owner.sh <aws|azure|gcp> release        after a successful infrastructure destroy
#   cloud_owner.sh <aws|azure|gcp> status [--json]
#   cloud_owner.sh <aws|azure|gcp> takeover --yes  explicit, for when the owner is gone
#
# EXIT  0 ok | 3 refused (owned by another environment) | 4 cannot read/write the record
# Fail-closed: if the record cannot be read (other than "does not exist") it refuses.
# Emergency override (logged): RUNSHORE_OWNER_GUARD=off
# Docs: docs/design-decisions/cloud-ownership-guard.md
###############################################################################
set -uo pipefail
ROOT="${RUNSHORE_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
cloud="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')"; cmd="${2:-}"; a3="${3:-}"; a4="${4:-}"
REC_NAME="runshore-owner.json"

usage() { echo "usage: cloud_owner.sh <aws|azure|gcp> guard <deploy|destroy> <target> | release | status [--json] | takeover --yes"; exit 2; }
case "${cloud}" in
    aws)   TF_DIR="${ROOT}/platform/cloud/aws/eks/terraform/live/dev";   CNAME="AWS" ;;
    azure) TF_DIR="${ROOT}/platform/cloud/azure/aks/terraform/live/dev"; CNAME="Azure" ;;
    gcp)   TF_DIR="${ROOT}/platform/cloud/gcp/gke/terraform/live/dev";   CNAME="GCP" ;;
    *) usage ;;
esac
OVR="${TF_DIR}/backend_override.tf"

# ---- this environment ---------------------------------------------------------
ME_ENV="${RUNSHORE_OWNER_ENV:-$(git -C "${ROOT}" symbolic-ref --short -q HEAD 2>/dev/null)}"; ME_ENV="${ME_ENV:-detached}"
ME_ENV="$(printf '%s' "${ME_ENV}" | tr -cd 'A-Za-z0-9._/-')"
ME_HOST="${RUNSHORE_OWNER_HOST:-$(hostname 2>/dev/null || uname -n)}"
ME_HOST="$(printf '%s' "${ME_HOST}" | tr -cd 'A-Za-z0-9._-')"
label_of() { case "$1" in macos) echo "Mac";; linux-k3s) echo "Linux (Lima VM)";; wsl-k3s) echo "Windows WSL2";; *) echo "$1";; esac; }
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
TO=""; command -v timeout >/dev/null 2>&1 && TO="timeout 30"
TMP="$(mktemp)"; trap 'rm -f "${TMP}" "${TMP}.w"' EXIT

# ---- where the record lives (from backend_override.tf) -------------------------
ov() { sed -nE "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"([^\"]*)\".*/\1/p" "${OVR}" 2>/dev/null | head -1; }
if [[ ! -f "${OVR}" ]]; then
    NOSHARED=1
else
    NOSHARED=0
    case "${cloud}" in
        aws)   B="$(ov bucket)"; R="$(ov region)"; K="$(dirname "$(ov key)")/${REC_NAME}"; WHERE="s3://${B}/${K}" ;;
        gcp)   B="$(ov bucket)"; K="$(ov prefix)/${REC_NAME}"; WHERE="gs://${B}/${K}" ;;
        azure) SA="$(ov storage_account_name)"; SRG="$(ov resource_group_name)"; CONT="$(ov container_name)"
               K="$(dirname "$(ov key)")/${REC_NAME}"; WHERE="azure://${SA}/${CONT}/${K}" ;;
    esac
fi

# ---- record I/O per cloud. rec_read: 0 = read into TMP, 1 = does not exist, 4 = error
akey() { ${TO} az storage account keys list -g "${SRG}" -n "${SA}" --query '[0].value' -o tsv 2>/dev/null; }
rec_read() {
    : > "${TMP}"
    case "${cloud}" in
    aws)
        local e; e="$(${TO} aws s3api head-object --bucket "${B}" --key "${K}" --region "${R}" 2>&1 >/dev/null)"
        if [[ -n "${e}" ]]; then printf '%s' "${e}" | grep -qE '404|Not Found|NoSuchKey' && return 1; return 4; fi
        ${TO} aws s3 cp "s3://${B}/${K}" "${TMP}" --region "${R}" >/dev/null 2>&1 || return 4 ;;
    gcp)
        local e; e="$(${TO} gcloud storage objects describe "gs://${B}/${K}" 2>&1 >/dev/null)"
        if [[ -n "${e}" ]]; then printf '%s' "${e}" | grep -qiE 'not found|404|matched no objects' && return 1; return 4; fi
        ${TO} gcloud storage cat "gs://${B}/${K}" > "${TMP}" 2>/dev/null || return 4 ;;
    azure)
        local k x; k="$(akey)"; [[ -n "${k}" ]] || return 4
        x="$(${TO} az storage blob exists --account-name "${SA}" --account-key "${k}" -c "${CONT}" -n "${K}" --query exists -o tsv 2>/dev/null)" || return 4
        [[ "${x}" == true ]] || { [[ "${x}" == false ]] && return 1; return 4; }
        ${TO} az storage blob download --account-name "${SA}" --account-key "${k}" -c "${CONT}" -n "${K}" -f "${TMP}" --no-progress >/dev/null 2>&1 || return 4 ;;
    esac
    return 0
}
rec_write() {   # writes TMP.w
    case "${cloud}" in
    aws)   ${TO} aws s3 cp "${TMP}.w" "s3://${B}/${K}" --region "${R}" --content-type application/json >/dev/null 2>&1 ;;
    gcp)   ${TO} gcloud storage cp "${TMP}.w" "gs://${B}/${K}" >/dev/null 2>&1 ;;
    azure) local k; k="$(akey)"; [[ -n "${k}" ]] || return 4
           ${TO} az storage blob upload --account-name "${SA}" --account-key "${k}" -c "${CONT}" -n "${K}" -f "${TMP}.w" --overwrite --no-progress >/dev/null 2>&1 ;;
    esac
}
rec_delete() {
    case "${cloud}" in
    aws)   ${TO} aws s3 rm "s3://${B}/${K}" --region "${R}" >/dev/null 2>&1 ;;
    gcp)   ${TO} gcloud storage rm "gs://${B}/${K}" >/dev/null 2>&1 ;;
    azure) local k; k="$(akey)"; [[ -n "${k}" ]] || return 4
           ${TO} az storage blob delete --account-name "${SA}" --account-key "${k}" -c "${CONT}" -n "${K}" >/dev/null 2>&1 ;;
    esac
}
field() { sed -nE "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"([^\"]*)\".*/\1/p" "${TMP}" | head -1; }
make_record() {   # <claimed_at> <last_action>
    printf '{\n  "env": "%s",\n  "label": "%s",\n  "host": "%s",\n  "repo": "%s",\n  "claimed_at": "%s",\n  "last_action": "%s",\n  "last_at": "%s"\n}\n' \
        "${ME_ENV}" "$(label_of "${ME_ENV}")" "${ME_HOST}" "${ROOT}" "$1" "$2" "$(now)" > "${TMP}.w"
}
owner_line() { echo "$(field label) ($(field host), branch $(field env)) since $(field claimed_at)"; }
is_mine() { [[ "$(field env)" == "${ME_ENV}" && "$(field host)" == "${ME_HOST}" ]]; }

# ---- commands --------------------------------------------------------------------
if [[ "${RUNSHORE_OWNER_GUARD:-on}" == off && "${cmd}" == guard ]]; then
    echo "[WARN] Cloud ownership guard is OFF (RUNSHORE_OWNER_GUARD=off) - ${CNAME} ${a3} ${a4} not checked"; exit 0
fi
if [[ "${NOSHARED}" -eq 1 ]]; then
    case "${cmd}" in
        status) [[ "${a3}" == --json ]] && echo "{\"cloud\":\"${cloud}\",\"tracked\":false}" || echo "${CNAME}: no shared Terraform state yet (no backend_override.tf) - ownership not tracked"; exit 0 ;;
        guard|release) echo "[INFO] ${CNAME}: no shared Terraform state yet - ownership not tracked"; exit 0 ;;
        takeover) echo "[INFO] ${CNAME}: no shared Terraform state yet - nothing to take over"; exit 0 ;;
        *) usage ;;
    esac
fi

case "${cmd}" in
guard)
    action="${a3}"; target="${a4}"
    [[ "${action}" == deploy || "${action}" == destroy ]] || usage
    echo "[CHECK] ${CNAME} ownership (${WHERE}) for ${action} ${target:-?}"
    rec_read; rc=$?
    if [[ ${rc} -eq 4 ]]; then
        echo "[STOP] Cannot read the ${CNAME} ownership record (${WHERE}). Not running ${action} ${target}."
        echo "       Check the ${CNAME} login. Emergency override: RUNSHORE_OWNER_GUARD=off (see docs/design-decisions/cloud-ownership-guard.md)."
        exit 4
    fi
    if [[ ${rc} -eq 0 ]] && ! is_mine; then
        echo "[STOP] ${CNAME} is owned by $(owner_line)."
        echo "       This environment is $(label_of "${ME_ENV}") (${ME_HOST}, branch ${ME_ENV}). ${action} ${target} refused."
        echo "       Run it in the owning environment, or use Take ownership if that environment is gone."
        exit 3
    fi
    if [[ ${rc} -eq 1 ]]; then
        if [[ "${action}" == deploy ]]; then   # dbplat-owner-claim-any-deploy (25 Nov 2026)
            make_record "$(now)" "deploy ${target}"
            rec_write || { echo "[STOP] Could not write the ${CNAME} ownership record (${WHERE})."; exit 4; }
            echo "[OK] ${CNAME} ownership claimed by $(label_of "${ME_ENV}") (${ME_HOST}, branch ${ME_ENV})"
        else
            echo "[OK] ${CNAME} has no owner yet - ${action} ${target} allowed"
        fi
        exit 0
    fi
    # mine: refresh last action
    make_record "$(field claimed_at)" "${action} ${target}"
    rec_write || echo "[WARN] Could not refresh the ${CNAME} ownership record (continuing: it is ours)"
    echo "[OK] ${CNAME} is owned by this environment ($(label_of "${ME_ENV}"), ${ME_HOST})"
    exit 0 ;;
release)
    rec_read; rc=$?
    [[ ${rc} -eq 1 ]] && { echo "[OK] ${CNAME}: no ownership record to release"; exit 0; }
    [[ ${rc} -eq 4 ]] && { echo "[WARN] ${CNAME}: cannot read the ownership record (${WHERE}) - not released"; exit 4; }
    if ! is_mine; then echo "[WARN] ${CNAME} record belongs to $(owner_line) - not released by this environment"; exit 3; fi
    rec_delete || { echo "[WARN] ${CNAME}: could not delete ${WHERE}"; exit 4; }
    echo "[OK] ${CNAME} ownership released (infrastructure destroyed)"; exit 0 ;;
status)
    rec_read; rc=$?
    if [[ "${a3}" == --json ]]; then
        case ${rc} in
            0) printf '{"cloud":"%s","tracked":true,"owned":true,"mine":%s,"env":"%s","label":"%s","host":"%s","claimed_at":"%s","last_action":"%s","last_at":"%s"}\n' \
                 "${cloud}" "$(is_mine && echo true || echo false)" "$(field env)" "$(field label)" "$(field host)" "$(field claimed_at)" "$(field last_action)" "$(field last_at)" ;;
            1) printf '{"cloud":"%s","tracked":true,"owned":false}\n' "${cloud}" ;;
            *) printf '{"cloud":"%s","tracked":true,"error":"cannot read ownership record"}\n' "${cloud}" ;;
        esac
    else
        case ${rc} in
            0) echo "${CNAME}: owned by $(owner_line); last: $(field last_action) at $(field last_at)$(is_mine && echo '  <- this environment')" ;;
            1) echo "${CNAME}: no owner (${WHERE})" ;;
            *) echo "${CNAME}: cannot read ${WHERE}" ;;
        esac
    fi
    [[ ${rc} -eq 4 ]] && exit 4; exit 0 ;;
takeover)
    [[ "${a3}" == --yes ]] || { echo "takeover needs --yes (it moves ownership to this environment)"; exit 2; }
    rec_read; rc=$?
    [[ ${rc} -eq 4 ]] && { echo "[STOP] Cannot read ${WHERE}"; exit 4; }
    prev="none"; [[ ${rc} -eq 0 ]] && prev="$(owner_line)"
    make_record "$(now)" "takeover (previous owner: ${prev})"
    rec_write || { echo "[STOP] Could not write ${WHERE}"; exit 4; }
    echo "[OK] ${CNAME} ownership taken by $(label_of "${ME_ENV}") (${ME_HOST}); previous owner: ${prev}"; exit 0 ;;
*) usage ;;
esac
