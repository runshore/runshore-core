#!/usr/bin/env bash
# Local-only tests for evidence lifecycle, atomic manifests and non-destructive recovery.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/runshore-evidence-lifecycle.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
source "$ROOT/shared/lib/evidence_lifecycle.sh"
PASS=0
FAIL=0
pass() { printf '[PASS] %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '[FAIL] %s\n' "$1"; FAIL=$((FAIL + 1)); }

if dir="$(evidence_run_begin "$TMP/evidence" diagnostics run-001)" && [[ -d "$dir" && -f "$dir/manifest.tsv" && -f "$dir/.runshore-evidence" ]]; then pass 'creates marked evidence run and manifest'; else fail 'creates marked evidence run and manifest'; fi
if grep -q $'^status\tcollecting$' "$dir/manifest.tsv"; then pass 'new run starts in collecting state'; else fail 'new run starts in collecting state'; fi
printf 'diagnostic payload must survive\n' > "$dir/capture.txt"
if evidence_run_mark "$dir" complete && grep -q $'^status\tcomplete$' "$dir/manifest.tsv"; then pass 'marks completed run atomically'; else fail 'marks completed run atomically'; fi
if [[ "$(cat "$dir/capture.txt")" == 'diagnostic payload must survive' ]]; then pass 'status update preserves evidence payload'; else fail 'status update preserves evidence payload'; fi
if ! evidence_run_begin "$TMP/evidence" diagnostics run-001 >/dev/null 2>&1; then pass 'refuses to overwrite an existing run'; else fail 'refuses to overwrite an existing run'; fi
if ! evidence_run_begin "$TMP/evidence" ../escape run-002 >/dev/null 2>&1; then pass 'rejects path traversal in category'; else fail 'rejects path traversal in category'; fi
if ! evidence_run_mark "$dir" deleted >/dev/null 2>&1; then pass 'rejects unsupported lifecycle status'; else fail 'rejects unsupported lifecycle status'; fi

stale="$(evidence_run_begin "$TMP/evidence" diagnostics run-stale)"
printf 'preserve this file\n' > "$stale/payload.log"
touch -t 200001010000 "$stale/manifest.tsv"
if inventory="$(evidence_retention_inventory "$TMP/evidence" 0)" && [[ "$inventory" == *$'collecting\t'*run-stale* ]]; then pass 'retention inventory identifies old collecting run'; else fail 'retention inventory identifies old collecting run'; fi
if recovery="$(evidence_recover_stale "$TMP/evidence" 0)" && [[ "$recovery" == *'Recovered interrupted evidence runs: 1'* ]] && grep -q $'^status\tinterrupted$' "$stale/manifest.tsv"; then pass 'recovery marks stale run interrupted'; else fail 'recovery marks stale run interrupted'; fi
if [[ -f "$stale/payload.log" && "$(cat "$stale/payload.log")" == 'preserve this file' ]]; then pass 'recovery never deletes evidence payload'; else fail 'recovery never deletes evidence payload'; fi
touch -t 200001010000 "$stale/manifest.tsv"
if inventory="$(evidence_retention_inventory "$TMP/evidence" 0)" && [[ "$inventory" == *$'interrupted\t'*run-stale* ]]; then pass 'inventory reports recovered state'; else fail 'inventory reports recovered state'; fi

printf '\nEvidence lifecycle regression summary: %s passed; %s failed.\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
