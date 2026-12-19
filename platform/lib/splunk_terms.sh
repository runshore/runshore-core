#!/usr/bin/env bash
# platform/lib/splunk_terms.sh (dbplat-splunk-terms) -- Splunk may only be started by someone
# who has accepted Splunk's terms. RunShore never accepts them on the user's behalf: the user
# reads them and sets "Splunk terms accepted" to yes in ADMIN, which stores
# SPLUNK_TERMS_ACCEPTED=yes in shared/secrets/runtime/secrets.env. Every Splunk DEPLOY
# (local Kubernetes, AWS, Azure, GCP, Docker) calls splunk_terms_require first.
# Test: bash platform/lib/splunk_terms_test.sh
SPLUNK_TERMS_URL="https://www.splunk.com/en_us/legal/splunk-general-terms.html"

# splunk_terms_accepted [repo root] -- 0 when the user accepted (environment or ADMIN).
splunk_terms_accepted() {
    local root="${1:-${ROOT_DIR:-.}}" v="${SPLUNK_TERMS_ACCEPTED:-}"
    local f="${DBPLAT_SECRETS_FILE:-${root}/shared/secrets/runtime/secrets.env}"
    if [[ -z "${v}" && -f "${f}" ]]; then
        v="$(sed -n 's/^SPLUNK_TERMS_ACCEPTED=//p' "${f}" | tail -1 | tr -d "\"' ")"
    fi
    [[ "$(printf '%s' "${v}" | tr '[:upper:]' '[:lower:]')" == "yes" ]]
}

# splunk_terms_require [repo root] -- says why and returns 1 when not accepted.
splunk_terms_require() {
    if splunk_terms_accepted "$@"; then
        echo "[OK] Splunk terms accepted by the user (ADMIN)"
        return 0
    fi
    echo "[BLOCKED] Splunk can only be deployed after you accept Splunk's terms."
    echo "          Read them: ${SPLUNK_TERMS_URL}"
    echo "          Then open ADMIN, set \"Splunk terms accepted\" to yes, and DEPLOY again."
    echo "          RunShore does not accept licence terms on your behalf."
    return 1
}
