#!/usr/bin/env bash
###############################################################################
# platform/lib/cloud_login.sh <aws|azure|gcp>
# Connects the cloud CLI with what was entered in setup / ADMIN, then checks it
# is ready to deploy -- the same check DEPLOY runs (deploy_identity_guard.sh).
#
#   aws    no AWS login yet -> the ADMIN access key and region go into the
#          AWS CLI profile (aws configure set)
#   gcp    not logged in    -> gcloud auth login (in a terminal), then the
#          ADMIN project is set when gcloud has none
#   azure  not logged in    -> az login --use-device-code (in a terminal)
#
# An existing working login is never replaced. Interactive sign-in only runs
# in a terminal (setup); from the web UI (VALIDATE) it says what to run.
# Never prints keys, secrets or passwords.
# Exit 0 = READY TO DEPLOY, 1 = NOT READY (reason printed).
###############################################################################
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=deploy_identity_guard.sh
source "${ROOT}/platform/lib/deploy_identity_guard.sh"

cloud="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')"
say() { printf '  %s\n' "$*"; }
interactive() { [[ -t 0 && -t 1 ]]; }

case "${cloud}" in aws|azure|gcp) ;; *) echo "usage: cloud_login.sh <aws|azure|gcp>"; exit 2 ;; esac

echo "=================================================="
echo " CLOUD LOGIN ($(printf '%s' "${cloud}" | tr '[:lower:]' '[:upper:]')) -- from setup / ADMIN"
echo "=================================================="
case "${cloud}" in
    aws)
        if ! command -v aws >/dev/null 2>&1; then
            say "aws CLI not installed"
        else
            key="$(_dig_admin AWS_ACCESS_KEY_ID)"; sec="$(_dig_admin AWS_SECRET_ACCESS_KEY)"; reg="$(_dig_admin AWS_REGION)"
            own=""
            for k in aws_access_key_id sso_session sso_start_url role_arn credential_process; do
                [[ -n "$(aws configure get "${k}" 2>/dev/null)" ]] && own=1
            done
            [[ -n "${AWS_ACCESS_KEY_ID:-}" ]] && own=1
            if aws sts get-caller-identity >/dev/null 2>&1; then
                say "AWS CLI already logged in -- left as it is"
            elif [[ -n "${own}" ]]; then
                say "AWS CLI has its own login that does not work -- left as it is (fix it with aws configure / aws sso login)"
            elif [[ -n "${key}" && -n "${sec}" ]]; then
                if aws configure set aws_access_key_id "${key}" && aws configure set aws_secret_access_key "${sec}"; then
                    say "AWS CLI: access key from ADMIN saved to the AWS CLI profile"
                else
                    say "AWS CLI: could not save the access key"
                fi
            else
                say "no AWS access key in ADMIN -- enter it in setup or ADMIN"
            fi
            if [[ -n "${reg}" && -z "${AWS_REGION:-}${AWS_DEFAULT_REGION:-}" && -z "$(aws configure get region 2>/dev/null)" ]]; then
                aws configure set region "${reg}" && say "AWS CLI: region ${reg} from ADMIN saved"
            fi
        fi
        ;;
    gcp)
        if ! command -v gcloud >/dev/null 2>&1; then
            say "gcloud not installed"
        else
            acc="$(gcloud config get-value account 2>/dev/null)" || true; [[ "${acc}" == "(unset)" ]] && acc=""
            if [[ -n "${acc}" ]]; then
                say "gcloud already logged in (${acc}) -- left as it is"
            elif interactive; then
                say "gcloud is not logged in -- signing in now (follow the link, paste the code back here)"
                gcloud auth login --no-launch-browser || say "gcloud sign-in did not complete"
            else
                say "gcloud is not logged in -- run: gcloud auth login   (or run setup: bash setup/setup.sh)"
            fi
            adm="$(_dig_admin GCP_PROJECT)"
            prj="$(gcloud config get-value project 2>/dev/null)" || true; [[ "${prj}" == "(unset)" ]] && prj=""
            if [[ -n "${adm}" && -z "${prj}" ]]; then
                gcloud config set project "${adm}" --quiet >/dev/null 2>&1 && say "gcloud: project ${adm} from ADMIN set"
            fi
        fi
        ;;
    azure)
        if ! command -v az >/dev/null 2>&1; then
            say "az CLI not installed"
        elif az account show >/dev/null 2>&1; then
            say "Azure CLI already logged in -- left as it is"
        elif interactive; then
            say "Azure CLI is not logged in -- signing in now (open the link, enter the code shown)"
            az login --use-device-code --output none || say "Azure sign-in did not complete"
        else
            say "Azure CLI is not logged in -- run: az login   (or run setup: bash setup/setup.sh)"
        fi
        ;;
esac
echo
# --connect-only: DEPLOY / DESTROY run their own check right after this.
[[ "${2:-}" == --connect-only ]] && exit 0

deploy_identity_check "${cloud}" verify
