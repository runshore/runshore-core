#!/usr/bin/env bash
# cluster_preflight_test.sh -- tests for cluster_preflight.sh with fake docker/kubectl.
# bash platform/lib/cluster_preflight_test.sh   (exit 0 = all pass)
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/preflight_test.XXXXXX")"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/repo/platform/lib" "$T/repo/runtime/state" "$T/repo/shared/config" "$T/bin"
cp "$HERE/cluster_preflight.sh" "$T/repo/platform/lib/"
echo '{"kubernetes":{"kube_context":"minikube"}}' > "$T/repo/shared/config/scopes.json"
cat > "$T/bin/docker" <<'EOF'
#!/usr/bin/env bash
case "${FAKE_DOCKER:-ok}" in ok) exit 0;; down) echo "Cannot connect" >&2; exit 1;; hang) sleep 60;; esac
EOF
cat > "$T/bin/kubectl" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "${FAKE_LOG}"
[ "${FAKE_KUBE:-ok}" = ok ] && { echo ok; exit 0; }; echo "Unable to connect to the server" >&2; exit 1
EOF
chmod +x "$T/bin/"*
export FAKE_LOG="$T/kubectl.log"
export DBPLAT_OS=Darwin   # the cases below are the macOS (minikube) behaviour
pass=0; fail=0
check() { # name expected_rc expected_text  -- env and args come before
    local name="$1" want="$2" text="$3"; shift 3
    local out rc
    out="$(env PATH="$T/bin:$PATH" "$@" bash "$T/repo/platform/lib/cluster_preflight.sh" "$CMD" 2>&1)"; rc=$?
    if [ "$rc" = "$want" ] && { [ -z "$text" ] && [ -z "$out" ] || [ -n "$text" ] && grep -qF -- "$text" <<<"$out"; }; then
        echo "  [PASS] $name"; pass=$((pass+1))
    else
        echo "  [FAIL] $name (rc=$rc, want $want)"; sed 's/^/         /' <<<"$out"; fail=$((fail+1))
    fi
}
CMD="bash observability/splunk/registration/kubernetes/mysql/unregister.sh"

echo '{"provider": "docker"}' > "$T/repo/runtime/state/scope.json"
check "scope docker: silent pass"            0 ""  FAKE_DOCKER=down
echo '{"provider": "aws"}' > "$T/repo/runtime/state/scope.json"
check "scope aws: left to cloud checks"      0 ""  FAKE_KUBE=down
echo '{"provider": "kubernetes"}' > "$T/repo/runtime/state/scope.json"
check "all answering: OK"                    0 "[PREFLIGHT] OK"
check "Docker down: plain message"           1 "Docker is not answering"  FAKE_DOCKER=down
check "Kubernetes down: plain message"       1 "Kubernetes (minikube) is not answering"  FAKE_KUBE=down
check "message says nothing changed + fix"   1 "click KUBERNETES DEPLOY"  FAKE_KUBE=down
s=$(date +%s)
check "Docker hung: stops at the time limit" 1 "Docker is not answering"  FAKE_DOCKER=hang
[ $(( $(date +%s) - s )) -le 25 ] && { echo "  [PASS] hung check took $(( $(date +%s) - s ))s (limit 15s)"; pass=$((pass+1)); } || { echo "  [FAIL] hung check too slow"; fail=$((fail+1)); }
echo '{"provider": "docker"}' > "$T/repo/runtime/state/scope.json"
CMD="SCOPE=kubernetes bash observability/pmm/registration/kubernetes/mysql/unregister.sh"
check "SCOPE=kubernetes in the command wins" 1 "Kubernetes (minikube) is not answering"  FAKE_KUBE=down
grep -q -- "--context minikube" "$FAKE_LOG" && { echo "  [PASS] asks the minikube context"; pass=$((pass+1)); } || { echo "  [FAIL] context"; fail=$((fail+1)); }

# Linux / WSL 2: local Kubernetes is k3s (scopes.json kube_context_linux); no Docker needed
echo '{"kubernetes":{"kube_context":"minikube","kube_context_linux":"k3s"}}' > "$T/repo/shared/config/scopes.json"
echo '{"provider": "kubernetes"}' > "$T/repo/runtime/state/scope.json"
CMD="bash observability/splunk/registration/kubernetes/mysql/unregister.sh"
: > "$FAKE_LOG"
check "Linux: k3s down: plain message"       1 "Kubernetes (k3s) is not answering"  DBPLAT_OS=Linux FAKE_KUBE=down
grep -q -- "--context k3s" "$FAKE_LOG" && { echo "  [PASS] Linux asks the k3s context"; pass=$((pass+1)); } || { echo "  [FAIL] Linux context"; fail=$((fail+1)); }
check "macOS with the same file: minikube"   1 "Kubernetes (minikube) is not answering"  DBPLAT_OS=Darwin FAKE_KUBE=down
check "Linux: Docker down does not matter"   0 "[PREFLIGHT] OK"  DBPLAT_OS=Linux FAKE_DOCKER=down

echo "  $pass passed, $fail failed"
[ "$fail" = 0 ]
