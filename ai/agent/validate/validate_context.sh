#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONTEXT="$SCRIPT_DIR/../context/build_context.sh"
[[ -x "$CONTEXT" ]] || { echo '[FAIL] build_context.sh is not executable'; exit 1; }
output="$($CONTEXT)"
grep -q '^AI_CONTEXT_BEGIN$' <<<"$output" || { echo '[FAIL] missing context start'; exit 1; }
grep -q '^AI_CONTEXT_END$' <<<"$output" || { echo '[FAIL] missing context end'; exit 1; }
! grep -Eiq '(password|passwd|secret|token|api[_-]?key)=' <<<"$output" || { echo '[FAIL] possible secret exposed'; exit 1; }
echo '[PASS] AI read-only context validation'
