#!/usr/bin/env bash
# platform/lib/local_cluster_test.sh -- tests local_cluster.sh with fake docker/minikube/k3s/sudo/kubectl.
#   bash platform/lib/local_cluster_test.sh   (exit 0 = all pass)
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/local_cluster_test.XXXXXX")"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"; LOGF="$T/calls.log"; : >"$LOGF"
for c in docker minikube k3s kubectl; do
  cat >"$T/bin/$c" <<STUB
#!/usr/bin/env bash
echo "$c \$*" >>"$LOGF"
case "$c \$*" in
  "kubectl config current-context") echo "\${FAKE_CTX:-}";;
  "docker image inspect missing"*|"docker pull -q missing"*|"k3s crictl pull missing"*) exit 1;;
esac
exit 0
STUB
done
printf '#!/usr/bin/env bash\n[ "$1" = -n ] && shift; [ "$1" = true ] && exit "${FAKE_SUDO_RC:-0}"; exec "$@"\n' >"$T/bin/sudo"
chmod +x "$T/bin/"*
pass=0; fail=0
t() { # name, expected rc, expected text in output, expected call in log, then env...
  local name="$1" want="$2" text="$3" call="$4"; shift 4; : >"$LOGF"
  local out rc; out="$(env PATH="$T/bin:$PATH" "$@" bash -c "source '$HERE/local_cluster.sh'; local_images_prepare \$IMGS" 2>&1)"; rc=$?
  if [[ "$rc" == "$want" ]] && grep -qF -- "$text" <<<"$out" && { [[ -z "$call" ]] || grep -qF -- "$call" "$LOGF"; }; then
    echo "  [PASS] $name"; pass=$((pass+1)); else echo "  [FAIL] $name (rc=$rc)"; sed 's/^/       /' <<<"$out"; sed 's/^/       log: /' "$LOGF"; fail=$((fail+1)); fi
}
t "minikube context: docker + minikube image load" 0 "loaded into minikube" "minikube image load img:1" KUBE_CONTEXT=minikube IMGS=img:1
t "k3s context: crictl pull, no docker"           0 "pulled into k3s"      "k3s crictl pull img:1"     KUBE_CONTEXT=k3s DBPLAT_TEST_NOT_ROOT=1 IMGS=img:1
grep -q '^docker' "$LOGF" && { echo "  [FAIL] k3s must not call docker"; fail=$((fail+1)); } || { echo "  [PASS] k3s never calls docker"; pass=$((pass+1)); }
t "k3s: missing image stops"                      1 "image not found: missing" "" KUBE_CONTEXT=k3s IMGS=missing
t "minikube: missing image stops"                 1 "image not found: missing" "" KUBE_CONTEXT=minikube IMGS=missing
t "k3s without password-less sudo: pod pulls"     0 "pulls it when the pod starts" "" KUBE_CONTEXT=k3s FAKE_SUDO_RC=1 DBPLAT_TEST_NOT_ROOT=1 IMGS=img:1
t "no context, Linux -> k3s"                      0 "pulled into k3s" "" KUBE_CONTEXT= FAKE_CTX= DBPLAT_OS=Linux IMGS=img:1
t "no context, macOS -> minikube"                 0 "loaded into minikube" "" KUBE_CONTEXT= FAKE_CTX= DBPLAT_OS=Darwin IMGS=img:1
echo "  $pass passed, $fail failed"; [[ "$fail" == 0 ]]
