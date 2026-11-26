#!/usr/bin/env bash
###############################################################################
# observability/newrelic/lib/licence.sh
#
# One way to find the New Relic licence key, used by New Relic DEPLOY and by
# every database's New Relic REGISTER (so they can never disagree).
# Order:
#   1. NRIA_LICENSE_KEY already set (the UI passes the ADMIN value this way)
#   2. NEW_RELIC_LICENSE_KEY already set
#   3. the ADMIN / setup store: shared/secrets/runtime/secrets.env
#   4. shared/env/newrelic.local.env, shared/env/newrelic.env
# Empty values and REPLACE_ME count as "not set". The key is never printed.
#
#   dbplat_newrelic_licence   -> exports NRIA_LICENSE_KEY, or explains and returns 1
# Needs ROOT_DIR.
###############################################################################

_dbplat_nr_usable() { [[ -n "${1:-}" && "${1}" != "REPLACE_ME" && "${1}" != *'${'* ]]; }

_dbplat_nr_from_file() {   # $1 file, $2 name -> value on stdout (no sourcing)
    [[ -f "$1" ]] || return 1
    local v
    v="$(grep -E "^[[:space:]]*(export[[:space:]]+)?$2=" "$1" 2>/dev/null | tail -1 | sed -E 's/^[^=]*=//; s/^["'\'']//; s/["'\'']$//')"
    _dbplat_nr_usable "$v" || return 1
    printf '%s' "$v"
}

dbplat_newrelic_licence() {
    local k="" f n
    if _dbplat_nr_usable "${NRIA_LICENSE_KEY:-}"; then
        k="${NRIA_LICENSE_KEY}"
    elif _dbplat_nr_usable "${NEW_RELIC_LICENSE_KEY:-}"; then
        k="${NEW_RELIC_LICENSE_KEY}"
    else
        for f in "${ROOT_DIR}/shared/secrets/runtime/secrets.env" \
                 "${ROOT_DIR}/shared/env/newrelic.local.env" \
                 "${ROOT_DIR}/shared/env/newrelic.env"; do
            for n in NRIA_LICENSE_KEY NEW_RELIC_LICENSE_KEY; do
                k="$(_dbplat_nr_from_file "$f" "$n")" && break 2
                k=""
            done
        done
    fi
    if [[ -z "$k" ]]; then
        echo "[FAIL] New Relic licence key is not set."
        echo "       Enter it in ADMIN (New Relic licence key) or in setup, then try again."
        return 1
    fi
    NRIA_LICENSE_KEY="$k"
    export NRIA_LICENSE_KEY
    dbplat_newrelic_licence_check || return 1   # dbplat-nr-key-check
}

# dbplat_newrelic_licence_check: asks New Relic whether it accepts NRIA_LICENSE_KEY
# (empty log batch to the key's region). Refused (401/403) -> explains, returns 1.
# New Relic unreachable -> warns and carries on. DBPLAT_SKIP_NR_KEY_CHECK=1 skips it.
dbplat_newrelic_licence_check() {
    [[ "${DBPLAT_SKIP_NR_KEY_CHECK:-}" == "1" ]] && return 0
    local k="${NRIA_LICENSE_KEY:-}" url code h
    case "$k" in
        eu*) url="https://log-api.eu.newrelic.com/log/v1" ;;
        *)   url="https://log-api.newrelic.com/log/v1" ;;
    esac
    command -v curl >/dev/null 2>&1 || { echo "[WARN] curl not found -- New Relic licence key not checked"; return 0; }
    h="$(umask 077; mktemp)" || return 0
    printf 'Api-Key: %s\n' "$k" > "$h"
    code="$(curl -s -o /dev/null -w '%{http_code}' -m 15 -X POST "$url" \
        -H 'Content-Type: application/json' -H @"$h" -d '[]' 2>/dev/null || true)"
    rm -f "$h"
    case "$code" in
        401|403)
            echo "[FAIL] New Relic refused the licence key (HTTP $code)."
            echo "       In New Relic: API keys -> Create a key -> type INGEST - LICENSE."
            echo "       Enter it in ADMIN (New Relic licence key), then try again."
            return 1 ;;
        2*|400|413)
            echo "[OK] New Relic licence key accepted" ;;
        *)
            echo "[WARN] Could not reach New Relic to check the licence key (HTTP ${code:-none}) -- continuing" ;;
    esac
    return 0
}
