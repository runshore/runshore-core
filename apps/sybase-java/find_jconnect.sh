#!/usr/bin/env bash
###############################################################################
# apps/sybase-java/find_jconnect.sh   (runshore-jconnect-find-v1)
# Prints the path of SAP jConnect 16.1 or newer (jconn42.jar) on stdout; messages go to stderr.
# The Customer Orders app loads com.sybase.jdbc42.jdbc.SybDriver, which only jconn42.jar has
# (jConnect 16.1+); an older jconn4.jar is refused.
#
# RunShore never supplies SAP software. jConnect comes with the customer's own SAP ASE or SAP Open
# Client installation (jConnect-16_1/classes/jconn42.jar); the SAP Software Download Center is
# https://support.sap.com/software.html. Looked for, in this order:
#   1. SYBASE_JCONNECT_JAR (environment, or shared/secrets/runtime/secrets.env)
#   2. the git-ignored copy observability/newrelic/registration/kubernetes/sybase/nri-db-build/jconn42.jar
#   3. SAP Open Client / ASE installed on this machine: $SYBASE, /opt/sap, /opt/sybase
#   4. the RunShore Sybase pod -- built from the customer's own ASE installer, so it has jConnect
#      (skipped with FIND_JCONNECT_NO_CLUSTER=1)
# A jar found by 3 or 4 is copied to 2 (git-ignored: **/jconn*.jar), so the next run and the
# ADMIN setup checklist find it at once.
###############################################################################
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CACHE="$ROOT/observability/newrelic/registration/kubernetes/sybase/nri-db-build/jconn42.jar"
SAP_URL="https://support.sap.com/software.html"
say() { echo "[jconnect] $*" >&2; }

# A real jConnect 16.1+ jar contains the jdbc42 driver class.
has_driver() {
    [[ -s "$1" ]] && python3 -c 'import sys, zipfile
sys.exit(0 if "com/sybase/jdbc42/jdbc/SybDriver.class" in zipfile.ZipFile(sys.argv[1]).namelist() else 1)' "$1" 2>/dev/null
}

# Copy into the git-ignored cache; print the path to use.
use_and_cache() {
    if [[ "$1" != "$CACHE" ]] && mkdir -p "$(dirname "$CACHE")" && cp "$1" "$CACHE.tmp" && mv -f "$CACHE.tmp" "$CACHE"; then
        say "copied to ${CACHE#$ROOT/} (git-ignored)"
        echo "$CACHE"
    else
        echo "$1"
    fi
}

# 1. Set by the customer
v="${SYBASE_JCONNECT_JAR:-}"
if [[ -z "$v" && -f "$ROOT/shared/secrets/runtime/secrets.env" ]]; then
    v="$(sed -n 's/^SYBASE_JCONNECT_JAR=//p' "$ROOT/shared/secrets/runtime/secrets.env" | tail -n 1)"
fi
[[ "$v" == "~/"* ]] && v="$HOME/${v#\~/}"
if [[ -n "$v" ]]; then
    if has_driver "$v"; then say "using SYBASE_JCONNECT_JAR: $v"; echo "$v"; exit 0; fi
    say "SYBASE_JCONNECT_JAR is set, but $v is not jConnect 16.1+ (jconn42.jar) -- looking elsewhere"
fi

# 2. Already here
if has_driver "$CACHE"; then echo "$CACHE"; exit 0; fi

# 3. SAP Open Client / ASE installed on this machine
for base in "${SYBASE:-}" /opt/sap /opt/sybase; do
    [[ -n "$base" && -d "$base" ]] || continue
    for jar in "$base"/jConnect-16_*/classes/jconn42.jar; do
        if has_driver "$jar"; then
            say "found in your SAP installation: $jar"
            use_and_cache "$jar"; exit 0
        fi
    done
done

# 4. The RunShore Sybase pod (the customer's own ASE image)
if [[ "${FIND_JCONNECT_NO_CLUSTER:-}" != 1 ]] && command -v kubectl >/dev/null 2>&1; then
    tmp="$(mktemp)"
    T=(); command -v timeout >/dev/null 2>&1 && T=(timeout 90)   # macOS has no timeout
    if "${T[@]}" kubectl exec -n sybase deploy/platform-sybase -c sybase -- \
        sh -c 'for j in /opt/sap/jConnect-16_*/classes/jconn42.jar; do [ -s "$j" ] && exec cat "$j"; done; exit 1' \
        > "$tmp" 2>/dev/null && has_driver "$tmp"; then
        say "taken from the RunShore Sybase pod (your SAP ASE installation)"
        use_and_cache "$tmp"; rm -f "$tmp"; exit 0
    fi
    rm -f "$tmp"
fi

say "SAP jConnect 16.1 or newer (jconn42.jar) was not found."
say "  RunShore does not supply SAP software. jConnect comes with your SAP ASE / SAP Open Client"
say "  installation (jConnect-16_1/classes/jconn42.jar). Any one of these works:"
say "  - deploy Sybase in RunShore first: jConnect is then taken from your ASE image"
say "  - install SAP Open Client on this machine (\$SYBASE, /opt/sap or /opt/sybase)"
say "  - export SYBASE_JCONNECT_JAR=/path/to/jconn42.jar"
say "  SAP Software Download Center (with your SAP licence): $SAP_URL"
exit 1
