#!/usr/bin/env bash
# cluster_preflight.sh -- dbplat-cluster-preflight
#
# Run by the UI backend (ui/backend/execution/cluster_preflight.go) in front of
# every local-Kubernetes action (paths with /kubernetes/), so a stopped or hung
# Docker Desktop / minikube is reported plainly -- instead of a misleading
# "namespace not found" or a long timeout from deep inside the script.
#
#   bash platform/lib/cluster_preflight.sh "<the command that will run>"
#
# Exit 0 : not the local Kubernetes scope (nothing to check), or all answering.
# Exit 1 : Docker or Kubernetes not answering. Read-only: changes nothing.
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
    # minikube on macOS, k3s on Linux / WSL 2 (same rule as resolve_scope.sh; DBPLAT_OS: tests only)
    if [[ "${DBPLAT_OS:-$(uname -s)}" == Linux ]]; then
        ctx="$(jq -r '.kubernetes.kube_context_linux // .kubernetes.kube_context // ""' "${ROOT}/shared/config/scopes.json" 2>/dev/null)"
    else
        ctx="$(jq -r '.kubernetes.kube_context // ""' "${ROOT}/shared/config/scopes.json" 2>/dev/null)"
    fi
fi
ctx="${ctx:-minikube}"

# macOS has no 'timeout' (same helper as platform/local/docker/restart.sh)
with_timeout() {
    local secs="$1"; shift
    if command -v perl >/dev/null 2>&1; then perl -e 'alarm shift; exec @ARGV' "${secs}" "$@"
    elif command -v timeout >/dev/null 2>&1; then timeout "${secs}" "$@"
    else "$@"; fi
}

down() {
    echo "[ERROR] $1 Nothing was run or changed."
    echo "        Fix: click KUBERNETES DEPLOY (it restarts Docker if needed and resumes the databases), then run this again."
    exit 1
}

# minikube runs inside Docker; k3s (Linux / WSL 2) runs on its own containerd -- Docker is not involved.
if [[ "${ctx}" == minikube* ]]; then
    echo "[PREFLIGHT] Local Kubernetes (${ctx}): are Docker and Kubernetes answering?"
else
    echo "[PREFLIGHT] Local Kubernetes (${ctx}): is Kubernetes answering?"
fi
if [[ "${ctx}" == minikube* ]] && command -v docker >/dev/null 2>&1; then
    echo "  \$ docker ps -q        (15 s limit)"
    with_timeout 15 docker ps -q >/dev/null 2>&1 \
        || down "Docker is not answering (stopped or hung) -- so Kubernetes (${ctx}) is down too."
fi
echo "  \$ kubectl --context ${ctx} get --raw=/readyz        (10 s limit)"
with_timeout 15 kubectl --context "${ctx}" --request-timeout=10s get --raw=/readyz >/dev/null 2>&1 \
    || down "Kubernetes (${ctx}) is not answering."
echo "[PREFLIGHT] OK"
echo
exit 0
