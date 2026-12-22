#!/usr/bin/env bash
# Verify supervisor PID-file lifecycle and child shutdown using a local sleeper.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/runshore-forward-test.XXXXXX")"
PASS=0; FAIL=0; SUP=""
pass() { printf '[PASS] %s\n' "$1"; PASS=$((PASS+1)); }
fail() { printf '[FAIL] %s\n' "$1"; FAIL=$((FAIL+1)); }
cleanup() { if [[ -n "$SUP" ]]; then kill -TERM "$SUP" 2>/dev/null || true; wait "$SUP" 2>/dev/null || true; fi; rm -rf "$TMP"; }
trap cleanup EXIT
PID_FILE="$TMP/supervisor.pid"
KEEP_FORWARDING_PID_FILE="$PID_FILE" KEEP_FORWARDING_CHECK_EVERY=1 \
  bash "$ROOT/platform/lib/keep_forwarding.sh" bash -c 'exec sleep 60' >"$TMP/log" 2>&1 &
SUP=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [[ -s "$PID_FILE" ]] && break; sleep 0.1; done
if [[ "$(cat "$PID_FILE" 2>/dev/null)" == "$SUP" ]]; then pass 'supervisor records its own PID'; else fail 'supervisor PID file'; fi
CHILD="$(pgrep -P "$SUP" 2>/dev/null | head -1)"
if [[ -n "$CHILD" ]] && kill -0 "$CHILD" 2>/dev/null; then pass 'supervisor starts and owns child process'; else fail 'supervisor child process'; fi
kill -TERM "$SUP" 2>/dev/null || true
wait "$SUP" 2>/dev/null || true
SUP=""
if [[ ! -e "$PID_FILE" ]]; then pass 'graceful stop removes owned PID file'; else fail 'PID file cleanup'; fi
if [[ -z "$CHILD" ]] || ! kill -0 "$CHILD" 2>/dev/null; then pass 'graceful stop terminates child'; else fail 'child termination'; fi
printf '\nPort-forward supervisor regression summary: %s passed; %s failed.\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
