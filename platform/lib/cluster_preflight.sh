#!/usr/bin/env bash
# cluster_preflight.sh -- dbplat-cluster-preflight
#
# Run by the UI backend (ui/backend/execution/cluster_preflight.go) in front of
# every local-Kubernetes action (paths with /kubernetes/), so a stopped or hung
# local Kubernetes is reported plainly -- instead of a misleading
# "namespace not found" or a long timeout from deep inside the script.
#
#   bash platform/lib/cluster_preflight.sh "<the command that will run>"
#
# Exit 0 : not the local Kubernetes scope (nothing to check), or all answering.
# Exit 1 : Kubernetes not answering. Read-only: changes nothing.
set -uo pipefail

CMD="${1:-}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# 1. Which scope will the command run in?  "SCOPE=x ..." in the command wins,
#    then SCOPE from the environment, then the UI's current scope.
scope=""
if [[ "${CMD}" =~ (^|[[:space:]])SCOPE=([A-Za-z]+) ]]; then scope="${BASH_REMATCH[2]}"; fi
[[ -n "${scope}" ]] || scope="${SCOPE:-}"
if [[ -z "${scope}" && -f "${ROOT}/runtime/state/scope.json" ]]; then
    scope="$(sed -n 's/.*"provider"[[:space:]]*:[[:space:]]*"\([A-Za-z]*\)".*/\1/p' "${ROOT}/runtime/state/scope.json" | head -1)"
fi
# Only the local Kubernetes scope. Clouds keep their own checks
# (cluster_deployed_guard.sh: "not deployed -- nothing to validate").
[[ "${scope}" == "kubernetes" ]] || exit 0

ctx=""
if command -v jq >/dev/null 2>&1 && [[ -f "${ROOT}/shared/config/scopes.json" ]]; then
    # K3s on Linux / WSL 2 and inside the macOS Lima guest (DBPLAT_OS: tests only)
    if [[ "${DBPLAT_OS:-$(uname -s)}" == Linux ]]; then
        ctx="$(jq -r '.kubernetes.kube_context_linux // .kubernetes.kube_context // ""' "${ROOT}/shared/config/scopes.json" 2>/dev/null)"
    else
        ctx="$(jq -r '.kubernetes.kube_context // ""' "${ROOT}/shared/config/scopes.json" 2>/dev/null)"
    fi
fi
ctx="${ctx:-minikube}"

# macOS has no 'timeout'
with_timeout() {
    local secs="$1"; shift
    if command -v perl >/dev/null 2>&1; then perl -e 'alarm shift; exec @ARGV' "${secs}" "$@"
    elif command -v timeout >/dev/null 2>&1; then timeout "${secs}" "$@"
    else "$@"; fi
}

down() {
    echo "[ERROR] $1 Nothing was run or changed."
    echo "        Fix: click KUBERNETES DEPLOY (it resumes the databases), then run this again."
    exit 1
}

echo "[PREFLIGHT] Local Kubernetes (${ctx}): is Kubernetes answering?"
echo "  \$ kubectl --context ${ctx} get --raw=/readyz        (10 s limit)"
with_timeout 15 kubectl --context "${ctx}" --request-timeout=10s get --raw=/readyz >/dev/null 2>&1 \
    || down "Kubernetes (${ctx}) is not answering."
echo "[PREFLIGHT] OK"
echo
exit 0
