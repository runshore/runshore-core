#!/usr/bin/env bash
# platform/lib/splunk_terms_test.sh -- checks platform/lib/splunk_terms.sh (dbplat-splunk-terms).
set -u
LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/splunk_terms.sh"
B="$(mktemp -d)"; trap 'rm -rf "$B"' EXIT
mkdir -p "$B/shared/secrets/runtime"; F="$B/shared/secrets/runtime/secrets.env"
PASS=0; FAIL=0
check() { # check <name> <expected 0|1> <env value or "-">
    local got
    if [[ "$3" == "-" ]]; then got="$(unset SPLUNK_TERMS_ACCEPTED; bash -c "source '$LIB'; splunk_terms_require '$B' >/dev/null; echo \$?")"
    else got="$(SPLUNK_TERMS_ACCEPTED="$3" bash -c "source '$LIB'; splunk_terms_require '$B' >/dev/null; echo \$?")"; fi
    if [[ "$got" == "$2" ]]; then echo "  PASS  $1"; PASS=$((PASS+1)); else echo "  FAIL  $1 (got $got, want $2)"; FAIL=$((FAIL+1)); fi
}
check "no settings file -> blocked" 1 -
: > "$F";                                         check "empty settings -> blocked" 1 -
echo 'SPLUNK_TERMS_ACCEPTED=no' > "$F";           check "no -> blocked" 1 -
echo 'SPLUNK_TERMS_ACCEPTED=yes' > "$F";          check "yes in ADMIN -> allowed" 0 -
echo 'SPLUNK_TERMS_ACCEPTED="Yes"' > "$F";        check "\"Yes\" (quoted, capital) -> allowed" 0 -
printf 'SPLUNK_TERMS_ACCEPTED=yes\nSPLUNK_TERMS_ACCEPTED=no\n' > "$F"; check "last value wins (no) -> blocked" 1 -
: > "$F";                                         check "environment yes -> allowed" 0 yes
out="$(unset SPLUNK_TERMS_ACCEPTED; bash -c "source '$LIB'; splunk_terms_require '$B'")"
if grep -q "splunk-general-terms" <<<"$out" && grep -q "ADMIN" <<<"$out"; then echo "  PASS  message names the terms and ADMIN"; PASS=$((PASS+1)); else echo "  FAIL  message"; FAIL=$((FAIL+1)); fi
echo "splunk_terms: ${PASS} passed, ${FAIL} failed"
[[ "$FAIL" -eq 0 ]]
