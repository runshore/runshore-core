#!/usr/bin/env bash
# observability/pmm/lib/token_env_test.sh  (dbplat-pmm-token-fresh)
# The case seen live: the app started VALIDATE with the OLD token in the environment, ensure_token
# saved a NEW one in ADMIN; the check must use the new one.   bash token_env_test.sh <repo>
set -u
ROOT="$(cd "${1:-.}" && pwd)"
B="$(mktemp -d "${TMPDIR:-/tmp}/tokenv.XXXXXX")"; trap 'rm -rf "$B"' EXIT
mkdir -p "$B/repo/observability/lib" "$B/repo/shared/secrets/runtime" "$B/bin"
cp "$ROOT/observability/lib/credential_checks.sh" "$B/repo/observability/lib/"
printf 'PMM_SERVER_TOKEN=glsa_NEW\n' > "$B/repo/shared/secrets/runtime/secrets.env"
cat > "$B/bin/kubectl" <<'K'
#!/usr/bin/env bash
read -r T; [ "$T" = glsa_NEW ] && echo 200 || echo 401
K
chmod +x "$B/bin/kubectl"
block="$(sed -n '/dbplat-pmm-token-fresh/,/^ *unset PMM_SERVER_TOKEN/p' "$ROOT/observability/pmm/deploy/kubernetes/validate.sh")"
[ -n "$block" ] || { echo "  [FAIL] fix not found in validate.sh"; exit 1; }
out="$(cd "$B" && PATH="$B/bin:$PATH" PMM_SERVER_TOKEN=glsa_OLD bash -c "$block
source repo/observability/lib/credential_checks.sh; check_pmm_token_k8s pmm pmm-0" 2>&1)"
if grep -q 'accepts the token' <<< "$out"; then echo "  [PASS] old token in the environment, new one in ADMIN: the check uses the new one"
else echo "  [FAIL] $out"; exit 1; fi
out="$(cd "$B" && PATH="$B/bin:$PATH" PMM_SERVER_TOKEN=glsa_OLD bash -c "source repo/observability/lib/credential_checks.sh; check_pmm_token_k8s pmm pmm-0" 2>&1)"
grep -q 'REJECTED' <<< "$out" && echo "  [PASS] without the fix it is rejected (the bug seen at 13:05)" || { echo "  [FAIL] test does not reproduce the bug: $out"; exit 1; }
