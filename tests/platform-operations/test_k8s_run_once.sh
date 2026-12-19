#!/usr/bin/env bash
# Mocked regression tests for platform/lib/k8s_run_once.sh.
# All kubectl operations are intercepted by a local mock.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/runshore-run-once-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
cat > "$T/bin/kubectl" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_CALL_LOG"
case "$*" in
  *" run "*)
    if [[ "${MOCK_CREATE_FAIL:-0}" == 1 ]]; then echo 'fixture image denied' >&2; exit 1; fi
    exit 0 ;;
  *".status.containerStatuses[0].state.terminated.exitCode"*) printf '%s\n' "${MOCK_EXIT_CODE:-0}" ;;
  *".status.containerStatuses[0].state.waiting.reason"*) printf '%s\n' "${MOCK_WAIT_REASON:-}" ;;
  *".status.phase"*) printf '%s\n' "${MOCK_PHASE:-Succeeded}" ;;
  *" logs "*) printf '%s\n' "${MOCK_LOG_OUTPUT:-diagnostic-output}" ;;
  *" get events "*) printf '%s\n' 'No events in mock fixture' ;;
  *" delete pod "*) exit 0 ;;
  *) exit 0 ;;
esac
MOCK
chmod +x "$T/bin/kubectl"
source "$ROOT/platform/lib/k8s_run_once.sh"
export PATH="$T/bin:$PATH" MOCK_CALL_LOG="$T/calls.log"
pass=0; fail=0
check() { if "$@"; then echo "[PASS] $1"; pass=$((pass+1)); else echo "[FAIL] $1"; fail=$((fail+1)); fi; }
: > "$MOCK_CALL_LOG"
if output="$(k8s_run_once test-ns test-pod busybox 2 -- echo hello)"; then
  if [[ "$output" == 'diagnostic-output' ]] && grep -q 'logs test-pod' "$MOCK_CALL_LOG" && grep -q 'delete pod test-pod' "$MOCK_CALL_LOG"; then echo '[PASS] completed pod returns logs and is cleaned up'; pass=$((pass+1)); else echo '[FAIL] completed pod output/cleanup'; fail=$((fail+1)); fi
else echo '[FAIL] completed pod execution'; fail=$((fail+1)); fi
: > "$MOCK_CALL_LOG"
if MOCK_CREATE_FAIL=1 k8s_run_once test-ns create-fail busybox 2 -- echo hello 2>"$T/create.err"; then echo '[FAIL] creation failure returns nonzero'; fail=$((fail+1)); else
  if grep -q 'fixture image denied' "$T/create.err"; then echo '[PASS] pod creation failure explains the reason'; pass=$((pass+1)); else echo '[FAIL] pod creation failure message'; fail=$((fail+1)); fi
fi
: > "$MOCK_CALL_LOG"
if MOCK_PHASE=Pending MOCK_WAIT_REASON=ImagePullBackOff k8s_run_once test-ns image-fail busybox 2 -- echo hello 2>"$T/wait.err"; then echo '[FAIL] image pull failure returns nonzero'; fail=$((fail+1)); else
  if grep -q 'ImagePullBackOff' "$T/wait.err" && grep -q 'delete pod image-fail' "$MOCK_CALL_LOG"; then echo '[PASS] image pull failure is reported and pod cleaned up'; pass=$((pass+1)); else echo '[FAIL] image pull failure diagnostics/cleanup'; fail=$((fail+1)); fi
fi
printf '\nKubernetes run-once tests: %s passed, %s failed.\n' "$pass" "$fail"
(( fail == 0 ))
