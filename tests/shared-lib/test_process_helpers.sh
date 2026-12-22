#!/usr/bin/env bash
# Portable process helper regression tests; no external services are used.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/runshore-process-test.XXXXXX")"
PASS=0; FAIL=0
pass() { printf '[PASS] %s\n' "$1"; PASS=$((PASS+1)); }
fail() { printf '[FAIL] %s\n' "$1"; FAIL=$((FAIL+1)); }
cleanup() { if [[ -n "${CHILD:-}" ]]; then kill "$CHILD" 2>/dev/null || true; wait "$CHILD" 2>/dev/null || true; fi; rm -rf "$TMP"; }
trap cleanup EXIT
source "$ROOT/shared/lib/process.sh"
sleep 30 & CHILD=$!
if is_running "$CHILD"; then pass 'is_running recognises a live PID'; else fail 'is_running live PID'; fi
if ! is_running 'not-a-pid'; then pass 'is_running rejects non-numeric PID'; else fail 'is_running non-numeric PID'; fi
if process_matches "$CHILD" 'sleep 30'; then pass 'process_matches recognises expected command'; else fail 'process_matches expected command'; fi
if ! process_matches "$CHILD" 'kubectl port-forward'; then pass 'process_matches rejects unrelated command'; else fail 'process_matches unrelated command'; fi
if process_pidfile_write "$TMP/state/worker.pid" "$CHILD"; then pass 'pidfile write creates parent and file'; else fail 'pidfile write'; fi
if [[ "$(process_pidfile_read "$TMP/state/worker.pid")" == "$CHILD" ]]; then pass 'pidfile read returns valid PID'; else fail 'pidfile read'; fi
printf 'invalid\n' > "$TMP/invalid.pid"
if ! process_pidfile_read "$TMP/invalid.pid" >/dev/null 2>&1; then pass 'pidfile read rejects malformed content'; else fail 'pidfile malformed content'; fi
process_pidfile_remove_owned "$TMP/state/worker.pid" 999999
if [[ -f "$TMP/state/worker.pid" ]]; then pass 'pidfile removal preserves another owner'; else fail 'pidfile ownership protection'; fi
process_pidfile_remove_owned "$TMP/state/worker.pid" "$CHILD"
if [[ ! -e "$TMP/state/worker.pid" ]]; then pass 'pidfile removal removes matching owner'; else fail 'pidfile matching owner removal'; fi
printf '\nProcess helper regression summary: %s passed; %s failed.\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
