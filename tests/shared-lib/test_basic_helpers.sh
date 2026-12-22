#!/usr/bin/env bash
set -Eeuo pipefail

# Isolated regression tests for shared/lib's basic shell helpers.
# No cloud, Kubernetes, database, or host service is contacted.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0

pass() { printf '[PASS] %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '[FAIL] %s\n' "$1"; FAIL=$((FAIL + 1)); }

# configuration.sh: source an environment file into the current shell.
# shellcheck source=../../shared/lib/configuration.sh
source "$ROOT/shared/lib/configuration.sh"
printf 'TEST_CONFIGURATION_VALUE=loaded\n' > "$TMP/test.env"
if load_env "$TMP/test.env" && [[ "${TEST_CONFIGURATION_VALUE:-}" == loaded ]]; then
    pass 'configuration: loads values into caller shell'
else
    fail 'configuration: loads values into caller shell'
fi

# filesystem.sh: create directories and preserve existing file contents.
# shellcheck source=../../shared/lib/filesystem.sh
source "$ROOT/shared/lib/filesystem.sh"
ensure_dir "$TMP/nested/path"
if [[ -d "$TMP/nested/path" ]]; then pass 'filesystem: creates nested directory'; else fail 'filesystem: creates nested directory'; fi
printf 'preserve-me\n' > "$TMP/keep.txt"
ensure_file "$TMP/keep.txt"
if [[ "$(cat "$TMP/keep.txt")" == preserve-me ]]; then pass 'filesystem: does not truncate existing file'; else fail 'filesystem: does not truncate existing file'; fi

# logging.sh: verify stable level/message formatting.
# shellcheck source=../../shared/lib/logging.sh
source "$ROOT/shared/lib/logging.sh"
if [[ "$(log_info 'hello world')" == '[INFO] hello world' ]] &&
   [[ "$(log_warn 'careful')" == '[WARN] careful' ]] &&
   [[ "$(log_error 'broken')" == '[ERROR] broken' ]]; then
    pass 'logging: INFO/WARN/ERROR formatting'
else
    fail 'logging: INFO/WARN/ERROR formatting'
fi

# process.sh: test the current shell and an impossible PID.
# shellcheck source=../../shared/lib/process.sh
source "$ROOT/shared/lib/process.sh"
if is_running "$BASHPID"; then pass 'process: detects current shell'; else fail 'process: detects current shell'; fi
if ! is_running 99999999; then pass 'process: rejects absent PID'; else fail 'process: rejects absent PID'; fi

# validation.sh: success path and fail-fast path in a child shell.
if bash -c 'source "$1"; require_command bash' _ "$ROOT/shared/lib/validation.sh"; then
    pass 'validation: accepts installed command'
else
    fail 'validation: accepts installed command'
fi
if bash -c 'source "$1"; require_command runshore-command-that-does-not-exist' _ "$ROOT/shared/lib/validation.sh" >/dev/null 2>&1; then
    fail 'validation: rejects missing command'
else
    pass 'validation: rejects missing command'
fi

printf '\nShared helper regression summary: %s passed; %s failed.\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
