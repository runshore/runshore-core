#!/usr/bin/env bash
# deploy_identity_guard.sh -- sourced by platform/cloud/<cloud>/orchestrator/{deploy,destroy}.sh
#
# deploy_identity_check <aws|azure|gcp> <block|show>
#   Prints who the cloud CLI will act as, next to the ADMIN (wizard) values.
#   block: returns 1 when the login is missing or the project/account differs
#          (unless DBPLAT_ALLOW_IDENTITY_MISMATCH=1).
#   show:  never fails.
#   verify: like block, but says READY / NOT READY TO DEPLOY (cloud_login.sh).
# Never prints keys, secrets or passwords.

_dig_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

_dig_admin() {  # value of KEY in the ADMIN store (empty if missing)
    local f="${DBPLAT_SECRETS_FILE:-${_dig_root}/shared/secrets/runtime/secrets.env}"
    [[ -f "${f}" ]] || return 0
    sed -n "s/^$1=//p" "${f}" | tail -1 | sed "s/^[\"']//; s/[\"']\$//"
}
_dig_line() { printf '  %-26s %s\n' "$1" "$2"; }
_dig_denied=""
_dig_can_deploy() {  # <aws region|azure|gcp project>: 1 only when the cloud REFUSES (no permission)
    local out=""
    case "$1" in
        aws)   [[ -n "${2:-}" ]] || return 0
               out="$(aws eks list-clusters --region "$2" --max-items 1 2>&1 >/dev/null)" || true ;;
        azure) out="$(az aks list -o none 2>&1)" || true ;;
        gcp)   [[ -n "${2:-}" ]] || return 0
               out="$(CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud container clusters list --project "$2" --limit 1 --format='value(name)' 2>&1 >/dev/null)" || true ;;
    esac
    if grep -qiE 'AccessDenied|not authorized|UnauthorizedOperation|AuthorizationFailed|PERMISSION_DENIED|does not have .*permission|Forbidden' <<<"${out}"; then
        _dig_denied="$(grep -m1 -iE 'AccessDenied|not authorized|UnauthorizedOperation|AuthorizationFailed|PERMISSION_DENIED|permission|Forbidden' <<<"${out}" | cut -c1-220)"
        return 1
    fi
    return 0
}

deploy_identity_check() {
    local cloud="" mode="" label="" stop=0 warn=0 why=""
    cloud="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')"; mode="${2:-show}"
    case "${mode}" in
        block)  label="DEPLOYING AS" ;;
        verify) label="CHECKING LOGIN FOR" ;;
        *)      label="DESTROYING AS" ;;
    esac
    echo "=================================================="
    echo " ${label} ($(printf '%s' "${cloud}" | tr '[:lower:]' '[:upper:]'))"
    echo "=================================================="
    case "${cloud}" in
        gcp)
            local acc="" prj="" adm="" grg=""
            command -v gcloud >/dev/null 2>&1 || { echo "  gcloud not installed"; stop=1; why="gcloud is not installed"; }
            if [[ ${stop} -eq 0 ]]; then
                acc="$(gcloud config get-value account 2>/dev/null)" || true
                prj="$(gcloud config get-value project 2>/dev/null)" || true; [[ "${prj}" == "(unset)" ]] && prj=""
                grg="$(gcloud config get-value compute/region 2>/dev/null)" || true; [[ "${grg}" == "(unset)" ]] && grg=""
                adm="$(_dig_admin GCP_PROJECT)"
                _dig_line "Google account:" "${acc:-NOT logged in}"
                _dig_line "Project (gcloud):" "${prj:-none}"
                _dig_line "Default region (gcloud):" "${grg:-not set (Terraform uses its own region)}"
                [[ -n "${GCP_PROJECT_ID:-}" && "${GCP_PROJECT_ID}" != "${prj}" ]] && _dig_line "GCP_PROJECT_ID (env):" "${GCP_PROJECT_ID}"
                _dig_line "Project in ADMIN:" "${adm:-not set}"
                if [[ -z "${acc}" ]]; then stop=1; why="not logged in to gcloud (run: gcloud auth login)"
                elif [[ -z "${prj}" ]]; then stop=1; why="no gcloud project set"
                elif ! _dig_can_deploy gcp "${prj}"; then
                    stop=1; why="the Google account ${acc} is not allowed to deploy in project ${prj} (it cannot list GKE clusters).
  ${_dig_denied}"
                elif [[ ! "${prj}" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]]; then
                    stop=1; why="the gcloud project setting is not a single valid GCP project ID (it looks like: $(printf '%s' "${prj}" | tr '\t\n' '  ' | cut -c1-40)...).
  Fix: gcloud config set project database-assessment-platform   (or your project ID)"
                elif [[ -n "${grg}" && ! "${grg}" =~ ^[a-z]+-[a-z]+[0-9]+$ ]]; then
                    stop=1; why="the gcloud default region is not a single valid GCP region (it looks like: $(printf '%s' "${grg}" | tr '\t\n' '  ' | cut -c1-40)...).
  Fix: gcloud config set compute/region europe-west2   (or: gcloud config unset compute/region)"
                elif [[ -n "${adm}" && "${adm}" != "${prj}" ]]; then
                    _dig_line "  -> same project?" "DIFFERENT"
                    stop=1; why="gcloud project '${prj}' is not the ADMIN project '${adm}'.
  Fix one of them: ADMIN -> GCP_PROJECT = ${prj}
               or: gcloud config set project ${adm}"
                elif [[ -n "${adm}" ]]; then _dig_line "  -> same project?" "MATCH"; fi
            fi
            ;;
        aws)
            local arn="" acct="" region="" adm_key="" adm_sec="" adm_reg="" adm_acct=""
            command -v aws >/dev/null 2>&1 || { echo "  aws not installed"; stop=1; why="aws CLI is not installed"; }
            if [[ ${stop} -eq 0 ]]; then
                arn="$(aws sts get-caller-identity --query Arn --output text 2>/dev/null)" || true
                acct="$(cut -d: -f5 <<<"${arn}")" || true
                region="${AWS_REGION:-${AWS_DEFAULT_REGION:-$(aws configure get region 2>/dev/null)}}" || true
                adm_key="$(_dig_admin AWS_ACCESS_KEY_ID)"; adm_sec="$(_dig_admin AWS_SECRET_ACCESS_KEY)"
                adm_reg="$(_dig_admin AWS_REGION)"
                _dig_line "AWS identity:" "${arn:-NOT logged in}"
                _dig_line "Region:" "${region:-none}"
                if [[ -n "${adm_key}" && -n "${adm_sec}" ]]; then
                    adm_acct="$(env -u AWS_PROFILE -u AWS_SESSION_TOKEN AWS_ACCESS_KEY_ID="${adm_key}" AWS_SECRET_ACCESS_KEY="${adm_sec}" \
                        aws sts get-caller-identity --query Account --output text 2>/dev/null)" || true
                    _dig_line "Account of ADMIN key:" "${adm_acct:-key not valid}"
                fi
                _dig_line "Region in ADMIN:" "${adm_reg:-not set}"
                if [[ -n "${region}" && ! "${region}" =~ ^[a-z]{2}(-gov)?-[a-z]+-[0-9]$ ]]; then
                    stop=1; why="the AWS region setting is not a single valid AWS region (it looks like: $(printf '%s' "${region}" | tr '\t' ' ' | cut -c1-40)...).
  Fix: aws configure set region eu-west-2   (or your region)"
                elif [[ -z "${arn}" ]]; then stop=1; why="not logged in to AWS (run: aws configure / aws sso login)"
                elif ! _dig_can_deploy aws "${region:-${adm_reg}}"; then
                    stop=1; why="the AWS identity ${arn} is not allowed to deploy (it cannot list EKS clusters).
  ${_dig_denied}
  Use your own AWS deploy key: ADMIN -> AWS Access Key ID / Secret, then VALIDATE."
                elif [[ -n "${adm_key}" && -z "${adm_acct}" ]]; then
                    warn=1; echo "  WARNING: the AWS key in ADMIN is not valid -- database backups will fail. Update it in ADMIN."
                elif [[ -n "${adm_acct}" && "${adm_acct}" != "${acct}" ]]; then
                    _dig_line "  -> same account?" "DIFFERENT"
                    stop=1; why="you are logged in to AWS account ${acct}, but the key in ADMIN belongs to account ${adm_acct}.
  Fix one of them: put a key for account ${acct} in ADMIN, or log the AWS CLI in to account ${adm_acct}."
                elif [[ -n "${adm_acct}" ]]; then _dig_line "  -> same account?" "MATCH"; fi
                if [[ -n "${adm_reg}" && -n "${region}" && "${adm_reg}" != "${region}" ]]; then
                    warn=1; echo "  WARNING: region ${region} differs from ADMIN region ${adm_reg}."
                fi
            fi
            ;;
        azure)
            local user="" sub="" subid="" loc=""
            command -v az >/dev/null 2>&1 || { echo "  az not installed"; stop=1; why="az CLI is not installed"; }
            if [[ ${stop} -eq 0 ]]; then
                user="$(az account show --query user.name -o tsv 2>/dev/null)" || true
                sub="$(az account show --query name -o tsv 2>/dev/null)" || true
                subid="$(az account show --query id -o tsv 2>/dev/null)" || true
                loc="$(az config get defaults.location --query value -o tsv 2>/dev/null)" || true
                _dig_line "Azure login:" "${user:-NOT logged in}"
                _dig_line "Subscription:" "${sub:--}"
                _dig_line "Default location (az):" "${loc:-not set (Terraform uses its own location)}"
                if [[ -z "${user}" ]]; then stop=1; why="not logged in to Azure (run: az login)"
                elif ! _dig_can_deploy azure; then
                    stop=1; why="the Azure login ${user} is not allowed to deploy in subscription ${sub} (it cannot list AKS clusters).
  ${_dig_denied}"
                elif [[ -n "${subid}" && ! "${subid}" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; then
                    stop=1; why="the active Azure subscription is not a single valid Azure subscription ID.
  Fix: az account set --subscription \"<subscription name or ID>\""
                elif [[ -n "${loc}" && ! "${loc}" =~ ^[a-z0-9]+$ ]]; then
                    stop=1; why="the az default location is not a single valid Azure location (it looks like: $(printf '%s' "${loc}" | tr '\t\n' '  ' | cut -c1-40)...).
  Fix: az config set defaults.location=uksouth   (or: az config unset defaults.location)"
                fi
            fi
            ;;
        *) return 0 ;;
    esac
    echo "=================================================="
    if [[ ${stop} -eq 1 ]]; then
        if [[ "${mode}" == verify ]]; then
            echo " NOT READY TO DEPLOY"
            echo " Reason: ${why}"
            echo "=================================================="
            return 1
        fi
        if [[ "${mode}" != block ]]; then
            echo " NOTE: ${why}"; echo; return 0
        elif [[ "${DBPLAT_ALLOW_IDENTITY_MISMATCH:-0}" == "1" ]]; then
            echo " OVERRIDDEN (DBPLAT_ALLOW_IDENTITY_MISMATCH=1): ${why}"; echo; return 0
        fi
        echo " DEPLOY STOPPED -- nothing was created."
        echo " Reason: ${why}"
        echo "=================================================="
        return 1
    fi
    if [[ "${mode}" == verify ]]; then
        [[ ${warn} -eq 1 ]] && echo " READY TO DEPLOY (warnings above)" || echo " READY TO DEPLOY"
    else
        [[ ${warn} -eq 1 ]] && echo " Continuing (warnings above)." || echo " OK"
    fi
    echo
    return 0
}
