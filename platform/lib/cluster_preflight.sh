#!/usr/bin/env bash
# cluster_preflight.sh -- dbplat-cluster-preflight
#
# PURPOSE
#   Check that the selected local Kubernetes context is responding before the
#   UI backend starts a Kubernetes-related operational script.
#
# WHERE TO RUN
#   Repository root, through the UI backend:
#     bash platform/lib/cluster_preflight.sh "<the command that will run>"
#
# PRIVILEGES
#   No elevated privileges are required.
#
# PREREQUISITES
#   bash, kubectl, and the repository's scope configuration.
#   jq is used when available to read the configured Kubernetes context.
#   Perl or the timeout utility provides an additional outer time limit.
#
# READ-ONLY GUARANTEE
#   This script only requests the Kubernetes /readyz endpoint. It does not
#   deploy, restart, modify, or delete Kubernetes resources.
#
# EXIT STATUS
#   0 - The command is outside the local Kubernetes scope, or Kubernetes is
#       responding.
#   1 - Kubernetes did not respond. The requested operational command is not
#       started by the caller.
#
# COMPATIBILITY NOTE
#   The existing minikube default and no-Perl/no-timeout fallback are retained
#   deliberately in this readability-only change. They need a separate
#   behaviour/safety decision and are not silently altered here.

set -uo pipefail

requested_command="${1:-}"
repository_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# Stage 1: Determine the scope associated with the requested command.
# Explicit command scope takes precedence over the environment and saved UI
# state, matching the existing command-wrapper contract.
selected_scope=""
if [[ "${requested_command}" =~ (^|[[:space:]])SCOPE=([A-Za-z]+) ]]; then
    selected_scope="${BASH_REMATCH[2]}"
fi

if [[ -z "${selected_scope}" ]]; then
    selected_scope="${SCOPE:-}"
fi

if [[ -z "${selected_scope}" && -f "${repository_root}/runtime/state/scope.json" ]]; then
    selected_scope="$(
        sed -n 's/.*"provider"[[:space:]]*:[[:space:]]*"\([A-Za-z]*\)".*/\1/p' \
            "${repository_root}/runtime/state/scope.json" |
            head -1
    )"
fi

# Cloud providers perform their own readiness checks. This helper is limited
# to local Kubernetes and remains a no-op for every other scope.
[[ "${selected_scope}" == "kubernetes" ]] || exit 0

# Stage 2: Resolve the Kubernetes context from shared configuration.
kubernetes_context=""
if command -v jq >/dev/null 2>&1 && [[ -f "${repository_root}/shared/config/scopes.json" ]]; then
    if [[ "${DBPLAT_OS:-$(uname -s)}" == Linux ]]; then
        # Linux, WSL2 and the Lima guest use the configured K3s context.
        kubernetes_context="$(
            jq -r '.kubernetes.kube_context_linux // .kubernetes.kube_context // ""' \
                "${repository_root}/shared/config/scopes.json" 2>/dev/null
        )"
    else
        # macOS uses the general Kubernetes context.
        kubernetes_context="$(
            jq -r '.kubernetes.kube_context // ""' \
                "${repository_root}/shared/config/scopes.json" 2>/dev/null
        )"
    fi
fi

# Preserve the existing default. See the compatibility note in the header.
kubernetes_context="${kubernetes_context:-minikube}"

# Stage 3: Bound the readiness request where a timeout utility is available.
# macOS commonly lacks `timeout`, hence the Perl option.
with_timeout() {
    local seconds="$1"
    shift

    if command -v perl >/dev/null 2>&1; then
        perl -e 'alarm shift; exec @ARGV' "${seconds}" "$@"
    elif command -v timeout >/dev/null 2>&1; then
        timeout "${seconds}" "$@"
    else
        # Existing fallback: kubectl still receives its own request timeout.
        "$@"
    fi
}

report_unavailable() {
    echo "[ERROR] $1 Nothing was run or changed."
    echo "        Fix: click KUBERNETES DEPLOY (it resumes the databases), then run this again."
    exit 1
}

# Stage 4: Perform the read-only Kubernetes readiness request.
echo "[PREFLIGHT] Local Kubernetes (${kubernetes_context}): is Kubernetes answering?"
echo "  \$ kubectl --context ${kubernetes_context} get --raw=/readyz        (10 s limit)"

with_timeout 15 kubectl \
    --context "${kubernetes_context}" \
    --request-timeout=10s \
    get --raw=/readyz >/dev/null 2>&1 ||
    report_unavailable "Kubernetes (${kubernetes_context}) is not answering."

echo "[PREFLIGHT] OK"
echo
exit 0
