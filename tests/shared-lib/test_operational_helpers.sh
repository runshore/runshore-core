#!/usr/bin/env bash
# Regression tests for shared operational helper libraries.
# Uses temporary fixtures only; no cloud, Kubernetes, database, or host actions.

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/runshore-shared-helpers.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0
pass() { printf '[PASS] %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '[FAIL] %s\n' "$1"; FAIL=$((FAIL + 1)); }

# discovery.sh: use a miniature repository fixture to verify stable sorted
# discovery and exclusion of the shared `common` database directory.
mkdir -p "$TMP/repo/shared/lib" \
    "$TMP/repo/db-platform/common/assessments/backup" \
    "$TMP/repo/db-platform/common/assessments/recovery" \
    "$TMP/repo/db-platform/mysql" "$TMP/repo/db-platform/postgres" \
    "$TMP/repo/observability/pmm" "$TMP/repo/observability/splunk"
cp "$ROOT/shared/lib/discovery.sh" "$TMP/repo/shared/lib/discovery.sh"
# The library derives its root from its own path, so the fixture remains isolated.
# shellcheck source=../../shared/lib/discovery.sh
source "$TMP/repo/shared/lib/discovery.sh"
if [[ "$(discover_platforms | paste -sd ',' -)" == 'mysql,postgres' ]]; then
    pass 'discovery: sorted database platforms; excludes common'
else
    fail 'discovery: database platform result'
fi
if [[ "$(discover_assessments | paste -sd ',' -)" == 'backup,recovery' ]]; then
    pass 'discovery: sorted assessment names'
else
    fail 'discovery: assessment result'
fi
if [[ "$(discover_observability | paste -sd ',' -)" == 'pmm,splunk' ]]; then
    pass 'discovery: sorted observability integrations'
else
    fail 'discovery: observability result'
fi

# lib.sh: environment values must be loaded into the caller; errors are
# reported for missing arguments and missing files without sourcing anything.
# shellcheck source=../../shared/lib/lib.sh
source "$ROOT/shared/lib/lib.sh"
printf 'RUNSHORE_TEST_ENV=loaded\n' > "$TMP/test.env"
if load_env "$TMP/test.env" && [[ "${RUNSHORE_TEST_ENV:-}" == loaded ]]; then
    pass 'lib: loads environment into caller shell'
else
    fail 'lib: environment loading'
fi
if out="$(load_env 2>&1)"; then
    fail 'lib: rejects missing environment path'
else
    [[ "$out" == *'load_env requires env file path'* ]] && pass 'lib: rejects missing environment path' || fail 'lib: missing-path diagnostic'
fi
if out="$(load_env "$TMP/not-found.env" 2>&1)"; then
    fail 'lib: rejects missing environment file'
else
    [[ "$out" == *'Missing env file'* ]] && pass 'lib: rejects missing environment file' || fail 'lib: missing-file diagnostic'
fi

# phase_summary.sh: exercise representative formatting helpers.
# shellcheck source=../../shared/lib/phase_summary.sh
source "$ROOT/shared/lib/phase_summary.sh"
if out="$(section 'TEST SECTION'; info 'Duration' '2 seconds'; success 'complete')" &&
   [[ "$out" == *'TEST SECTION'* && "$out" == *'Duration'* && "$out" == *'complete'* ]]; then
    pass 'phase summary: section, info and success output'
else
    fail 'phase summary: formatted output'
fi
if out="$(show_orders 'ORDER' first second)" && [[ "$out" == *first* && "$out" == *second* ]]; then
    pass 'phase summary: preserves ordered items'
else
    fail 'phase summary: ordered items'
fi
if out="$(printf 'line one\nline two\n' | show_scoreboard)" && [[ "$out" == *'RECOVERY SCOREBOARD'* && "$out" == *'line two'* ]]; then
    pass 'phase summary: reads scoreboard from stdin'
else
    fail 'phase summary: scoreboard input'
fi

# replication_scorecard.sh: marker detection and display/evidence output.
# shellcheck source=../../shared/lib/replication_scorecard.sh
source "$ROOT/shared/lib/replication_scorecard.sh"
printf 'replica-ready\n' > "$TMP/evidence.txt"
if [[ "$(rs_present "$TMP/evidence.txt" 'replica-ready')" == present &&
      "$(rs_present "$TMP/evidence.txt" 'not-present')" == absent &&
      "$(rs_present "$TMP/missing.txt" 'replica-ready')" == absent ]]; then
    pass 'replication scorecard: marker presence and absence'
else
    fail 'replication scorecard: marker detection'
fi
out="$(replication_scorecard PostgreSQL "$TMP/scorecard.txt" \
    'Replication|streaming|streaming|PASS' 'Lag|-|-|N/A')"
if [[ "$out" == *'REPLICATION SCORECARD'* && "$out" == *'PostgreSQL'* &&
      "$out" == *'Replication'* && -s "$TMP/scorecard.txt" ]] &&
   grep -qF 'Replication' "$TMP/scorecard.txt"; then
    pass 'replication scorecard: renders and appends evidence'
else
    fail 'replication scorecard: output/evidence'
fi

printf '\nOperational helper regression summary: %s passed; %s failed.\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
