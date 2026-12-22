#!/usr/bin/env bash
# Mocked tests for helm_compat.sh. No Helm release or cluster is contacted.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/helm-compat-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
cat > "$T/bin/helm" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$HELM_CALL_LOG"
case "${HELM_FAKE_MODE:-success}:$*" in
  conflict:upgrade*)
    if [[ " $* " == *" --force-conflicts "* ]]; then exit 0; fi
    echo 'Error: Apply failed with 1 conflict' >&2; exit 1 ;;
  failure:upgrade*) echo 'Error: chart validation failed' >&2; exit 7 ;;
  *) exit 0 ;;
esac
STUB
chmod +x "$T/bin/helm"
export HELM_CALL_LOG="$T/helm.log"
pass=0; fail=0
run_case() {
  local name="$1" mode="$2" command_text="$3" want_rc="$4" expected_calls="$5" expected_output="$6"
  : > "$HELM_CALL_LOG"
  local out rc calls
  out="$(env PATH="$T/bin:$PATH" HELM_CALL_LOG="$HELM_CALL_LOG" HELM_FAKE_MODE="$mode" bash -c 'source "$1"; eval "$2"' _ "$HERE/helm_compat.sh" "$command_text" 2>&1)"; rc=$?
  calls="$(wc -l < "$HELM_CALL_LOG" | tr -d ' ')"
  if [[ "$rc" == "$want_rc" && "$calls" == "$expected_calls" ]] && { [[ -z "$expected_output" ]] || grep -qF -- "$expected_output" <<<"$out"; }; then
    echo "[PASS] $name"; pass=$((pass+1))
  else
    echo "[FAIL] $name (rc=$rc expected=$want_rc calls=$calls expected=$expected_calls)"; sed 's/^/  /' <<<"$out"; cat "$HELM_CALL_LOG"; fail=$((fail+1))
  fi
}
run_case 'non-upgrade commands pass through once' success 'helm list' 0 1 ''
run_case 'successful upgrade is not retried' success 'helm upgrade demo ./chart' 0 1 ''
run_case 'field ownership conflict retries once with force flag' conflict 'helm upgrade demo ./chart' 0 2 '--force-conflicts'
run_case 'unrelated upgrade failure is not retried' failure 'helm upgrade demo ./chart' 7 1 'chart validation failed'
echo "Helm compatibility: $pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
