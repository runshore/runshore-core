#!/usr/bin/env bash
# Mocked tests for provider_context_guard.sh. No cloud or cluster access.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/provider-context-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
cat > "$T/bin/kubectl" <<'STUB'
#!/usr/bin/env bash
if [[ "$*" == "config current-context" ]]; then
  printf '%s\n' "${FAKE_CONTEXT:-}"
  exit 0
fi
exit 0
STUB
chmod +x "$T/bin/kubectl"
pass=0; fail=0
check() {
  local name="$1" want="$2" expected="$3"; shift 3
  local out rc
  out="$(env PATH="$T/bin:$PATH" "$@" bash -c 'source "$1"; provider_context_guard' _ "$HERE/provider_context_guard.sh" 2>&1)"; rc=$?
  if [[ "$rc" == "$want" ]] && grep -qF -- "$expected" <<<"$out"; then
    echo "[PASS] $name"; pass=$((pass+1))
  else
    echo "[FAIL] $name (rc=$rc expected=$want)"; sed 's/^/  /' <<<"$out"; fail=$((fail+1))
  fi
}
check 'AWS EKS accepts ARN context' 0 '[OK] AWS/EKS context validated' CLOUD_PROVIDER=aws PLATFORM_TYPE=eks FAKE_CONTEXT='arn:aws:eks:eu-west-2:123456789012:cluster/demo'
check 'AWS EKS rejects non-EKS context' 1 'not an AWS EKS context' CLOUD_PROVIDER=aws PLATFORM_TYPE=eks FAKE_CONTEXT=k3s
check 'AWS EKS enforces expected cluster' 1 'Expected cluster: production' CLOUD_PROVIDER=aws PLATFORM_TYPE=eks AWS_EXPECTED_CLUSTER=production FAKE_CONTEXT='arn:aws:eks:eu-west-2:123456789012:cluster/staging'
check 'Azure AKS accepts expected context' 0 '[OK] Azure/AKS context validated' CLOUD_PROVIDER=azure PLATFORM_TYPE=aks AZURE_EXPECTED_CONTEXT=demo-aks FAKE_CONTEXT=demo-aks
check 'Azure AKS rejects wrong context' 1 'Azure/AKS deployment blocked' CLOUD_PROVIDER=azure PLATFORM_TYPE=aks AZURE_EXPECTED_CONTEXT=demo-aks FAKE_CONTEXT=other-aks
check 'GCP GKE accepts GKE context' 0 '[OK] GCP/GKE context validated' CLOUD_PROVIDER=gcp PLATFORM_TYPE=gke FAKE_CONTEXT=gke_project_europe-west2_demo
check 'GCP GKE rejects non-GKE context' 1 'not a GKE context' CLOUD_PROVIDER=gcp PLATFORM_TYPE=gke FAKE_CONTEXT=k3s
check 'missing context fails closed' 1 'No active kubectl context' CLOUD_PROVIDER=aws PLATFORM_TYPE=eks FAKE_CONTEXT=
echo "Provider context guard: $pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
