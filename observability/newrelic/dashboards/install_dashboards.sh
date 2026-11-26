#!/usr/bin/env bash
###############################################################################
# observability/newrelic/dashboards/install_dashboards.sh  (dbplat-workload-dashboards)
# Creates or updates the New Relic dashboards (dbplat-*.json here; layout from
# build_workload_dashboards.py) and records their links for CONNECTION INFO.
# Needs the "New Relic User API key" (ADMIN). Every scope (the dashboards live in
# New Relic). Run by New Relic DEPLOY; safe to run again. The key is never printed.
###############################################################################
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="${ROOT_DIR:-$(cd "${DIR}/../../.." && pwd)}"
SECRETS="${ROOT_DIR}/shared/secrets/runtime/secrets.env"
val() { [[ -f "${SECRETS}" ]] && sed -n "s/^$1=//p" "${SECRETS}" | tail -1 | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//"; }
KEY="${NEW_RELIC_USER_API_KEY:-$(val NEW_RELIC_USER_API_KEY)}"
if [[ -z "${KEY}" || "${KEY}" == REPLACE_ME* ]]; then
  echo "[INFO] New Relic dashboards skipped: add the New Relic User API key in ADMIN (one.newrelic.com -> API keys -> type USER)"
  exit 0
fi
LIC="${NEW_RELIC_LICENSE_KEY:-$(val NEW_RELIC_LICENSE_KEY)}"
ACCOUNT="${NEW_RELIC_ACCOUNT_ID:-$(val NEW_RELIC_ACCOUNT_ID)}"
[[ "${ACCOUNT}" =~ ^[0-9]+$ ]] || ACCOUNT=0
ENDPOINT="https://api.newrelic.com/graphql"
# EU accounts: licence keys start with "eu"
[[ "${LIC}" == eu* || "${LIC}" == EU* ]] && ENDPOINT="https://api.eu.newrelic.com/graphql"
HDR="$(mktemp)"; chmod 600 "${HDR}"; trap 'rm -f "${HDR}"' EXIT
printf 'API-Key: %s\n' "${KEY}" > "${HDR}"
python3 -I "${DIR}/install_dashboards.py" --dir "${DIR}" --header "${HDR}" --endpoint "${ENDPOINT}" \
  --account "${ACCOUNT}" --state "${ROOT_DIR}/runtime/state/newrelic/dashboards.json"
