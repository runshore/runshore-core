#!/usr/bin/env bash
# Mocked regression tests for platform/lib/k8s_disk_check.sh.
# No cluster access: kubectl is replaced by a deterministic local fixture.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/runshore-disk-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
cat > "$T/bin/kubectl" <<'MOCK'
#!/usr/bin/env bash
case " $* " in
  *" get nodes "*) printf 'node-a\n' ;;
  *" get --raw "*) printf '%s\n' "${MOCK_DISK_JSON-}" ;;
  *) echo "unexpected kubectl call: $*" >&2; exit 90 ;;
esac
MOCK
chmod +x "$T/bin/kubectl"
# shellcheck source=../../platform/lib/k8s_disk_check.sh
source "$ROOT/platform/lib/k8s_disk_check.sh"
pass=0; fail=0
check() { local name="$1" expected_rc="$2" expected_text="$3"; shift 3; local out rc=0; out="$(PATH="$T/bin:$PATH" "$@" 2>&1)" || rc=$?; if [[ "$rc" == "$expected_rc" ]] && grep -Fq "$expected_text" <<<"$out"; then echo "[PASS] $name"; pass=$((pass+1)); else echo "[FAIL] $name (rc=$rc)"; printf '%s\n' "$out"; fail=$((fail+1)); fi; }
run_check() { dbplat_check_node_disk; }
export -f dbplat_check_node_disk
# Invoke in a subshell with the mock PATH and JSON fixture.
case_run() { PATH="$T/bin:$PATH" MOCK_DISK_JSON="$1" bash -c 'source "$1"; dbplat_check_node_disk' _ "$ROOT/platform/lib/k8s_disk_check.sh"; }
set +e
out="$(case_run '{"node":{"fs":{"availableBytes":21474836480,"capacityBytes":107374182400}}}')"; rc=$?; set -e
if [[ $rc -eq 0 ]] && grep -q '\[PASS\] Node node-a disk' <<<"$out"; then echo '[PASS] healthy disk reports PASS'; pass=$((pass+1)); else echo '[FAIL] healthy disk'; fail=$((fail+1)); fi
set +e
out="$(case_run '{"node":{"fs":{"availableBytes":5368709120,"capacityBytes":107374182400}}}')"; rc=$?; set -e
if [[ $rc -eq 0 ]] && grep -q '\[WARN\] Node node-a disk getting full' <<<"$out"; then echo '[PASS] low disk reports WARN without failing'; pass=$((pass+1)); else echo '[FAIL] low disk warning'; fail=$((fail+1)); fi
set +e
out="$(case_run '{"node":{"fs":{"availableBytes":1073741824,"capacityBytes":107374182400}}}')"; rc=$?; set -e
if [[ $rc -eq 1 ]] && grep -q '\[ERROR\] Node node-a disk almost full' <<<"$out"; then echo '[PASS] critically low disk fails closed'; pass=$((pass+1)); else echo '[FAIL] critical disk'; fail=$((fail+1)); fi
set +e
out="$(case_run '{}')"; rc=$?; set -e
if [[ $rc -eq 0 ]] && grep -q '\[WARN\] Could not read disk space' <<<"$out"; then echo '[PASS] unreadable metrics warn without false failure'; pass=$((pass+1)); else echo '[FAIL] unreadable metrics'; fail=$((fail+1)); fi
printf '\nKubernetes disk-check tests: %s passed, %s failed.\n' "$pass" "$fail"
(( fail == 0 ))
