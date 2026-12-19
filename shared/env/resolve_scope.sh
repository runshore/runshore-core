#!/usr/bin/env bash
# shared/env/resolve_scope.sh
#
# Source this from any script that needs to know which cluster it's
# talking to. Requires the caller to have already set SCOPE (one of:
# kubernetes, aws, azure, gcp) as an environment variable
# BEFORE sourcing this file -- e.g.:
#
#   SCOPE="kubernetes" source "${ROOT_DIR}/shared/env/resolve_scope.sh"
#
# On success, exports:
#   PLATFORM_TYPE   -- e.g. "kubeadm", "eks", "aks", "gke"
#   KUBE_CONTEXT    -- the exact --context value to pass to kubectl,
#                      or empty string for scopes that don't use one
#                      (none in the containerd edition)
#
# Deliberately fails LOUD and immediately if SCOPE is unset or
# unrecognized -- this is the fix for the class of bug that already
# hit this project twice: a script silently assuming/defaulting to
# the wrong cluster instead of refusing to run. An unbound-variable
# crash deep inside a deploy script (PLATFORM_TYPE: unbound variable)
# is strictly better than a script that "worked" but ran against the
# wrong cluster because nobody told it which one to use.
#
# Reads shared/config/scopes.json as the single source of truth --
# the same file proxy.js reads for its SCOPE_CONTEXT_MAP. Never
# duplicate this table anywhere else; edit scopes.json only.
#
# Also WRITES shared/env/state.env on every successful resolution --
# a flat, sourceable snapshot of the values just resolved, for any
# script that isn't updated to source this resolver directly yet (or
# a human debugging who just wants to `cat` the current state). Unlike
# the old platform.env, this file is fully generated on every run --
# never hand-edited, never goes stale, and always reflects whichever
# SCOPE the most recent invocation actually resolved. Treat it as a
# read-only log of "what did the last resolution decide", not a
# source of truth in its own right.

SCRIPT_SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCOPES_JSON="${SCRIPT_SELF_DIR}/../config/scopes.json"
STATE_ENV_FILE="${SCRIPT_SELF_DIR}/state.env"

if [[ -z "${SCOPE:-}" ]]; then
    echo "[FATAL] resolve_scope.sh: SCOPE is not set." >&2
    echo "        The calling script/orchestrator must set SCOPE explicitly" >&2
    echo "        before sourcing this file, e.g.:" >&2
    echo "          SCOPE=\"kubernetes\" \"\$0\" ..." >&2
    echo "        Valid values: kubernetes, aws, azure, gcp" >&2
    return 1 2>/dev/null || exit 1
fi

# runshore-containerd-no-docker: this edition has no Docker runtime (fail closed).
if [[ "${SCOPE}" == "docker" ]]; then
    echo "[FATAL] resolve_scope.sh: SCOPE=\"docker\" is not supported in the RunShore containerd edition (supported: kubernetes, aws, azure, gcp; Docker lives in runshore-v2)." >&2
    return 1 2>/dev/null || exit 1
fi

if [[ ! -f "${SCOPES_JSON}" ]]; then
    echo "[FATAL] resolve_scope.sh: canonical scope table not found at ${SCOPES_JSON}" >&2
    return 1 2>/dev/null || exit 1
fi

if ! command -v jq >/dev/null 2>&1; then
    echo "[FATAL] resolve_scope.sh: jq is required to parse ${SCOPES_JSON}" >&2
    return 1 2>/dev/null || exit 1
fi

_SCOPE_ENTRY="$(jq -r --arg scope "${SCOPE}" '.[$scope] // empty' "${SCOPES_JSON}")"

if [[ -z "${_SCOPE_ENTRY}" ]]; then
    echo "[FATAL] resolve_scope.sh: SCOPE=\"${SCOPE}\" is not a recognized scope." >&2
    echo "        Valid values (from ${SCOPES_JSON}):" >&2
    jq -r 'keys[] | select(. != "_comment") | "          - " + .' "${SCOPES_JSON}" >&2
    return 1 2>/dev/null || exit 1
fi

export PLATFORM_TYPE
export KUBE_CONTEXT

PLATFORM_TYPE="$(jq -r --arg scope "${SCOPE}" '.[$scope].platform_type' "${SCOPES_JSON}")"
KUBE_CONTEXT="$(jq -r --arg scope "${SCOPE}" '.[$scope].kube_context // ""' "${SCOPES_JSON}")"
# The macOS app runs inside its Ubuntu Lima guest, so all local hosts use the Linux k3s context.
# DBPLAT_OS overrides the detected OS (tests only).
if [[ "${DBPLAT_OS:-$(uname -s)}" == Linux ]]; then
    _lc="$(jq -r --arg scope "${SCOPE}" '.[$scope].kube_context_linux // ""' "${SCOPES_JSON}")"
    [[ -n "${_lc}" ]] && KUBE_CONTEXT="${_lc}"
    unset _lc
fi

unset _SCOPE_ENTRY

# Cloud contexts carry the account / project in their name: use this machine's
# context for the cluster (exact name, EKS ARN ".../<name>", GKE "gke_..._<name>").
if [[ -n "${KUBE_CONTEXT}" ]] && command -v kubectl >/dev/null 2>&1; then
    _ctxs="$(kubectl config get-contexts -o name 2>/dev/null)"
    if ! grep -qxF "${KUBE_CONTEXT}" <<<"${_ctxs}"; then
        _m="$(grep -E "(^|[/_])${KUBE_CONTEXT}\$" <<<"${_ctxs}" | head -1)"
        [[ -n "${_m}" ]] && KUBE_CONTEXT="${_m}"
    fi
    unset _ctxs _m
fi

echo "[INFO] resolve_scope.sh: SCOPE=\"${SCOPE}\" -> PLATFORM_TYPE=\"${PLATFORM_TYPE}\", KUBE_CONTEXT=\"${KUBE_CONTEXT:-<none>}\"" >&2

# Generated snapshot -- overwritten in full on every resolution, never
# appended to. Anything reading this file gets exactly what the most
# recent resolve_scope.sh call decided, nothing stale left over from
# a previous scope.
# runshore-platform-gate-v1: RESOLVE_SCOPE_READONLY=1 resolves the scope without making it the
# "current" one (read-only callers such as platform/lib/platform_state.sh). Default: unchanged.
if [[ "${RESOLVE_SCOPE_READONLY:-0}" != 1 ]]; then
cat > "${STATE_ENV_FILE}" <<STATE_EOF
# GENERATED by resolve_scope.sh -- do not hand-edit.
# Last resolved: $(date -u +"%Y-%m-%dT%H:%M:%SZ")
# This is a snapshot of the most recent scope resolution, written for
# scripts/tooling that expect a flat sourceable env file rather than
# calling resolve_scope.sh directly. Treat as read-only.
export SCOPE="${SCOPE}"
export PLATFORM_TYPE="${PLATFORM_TYPE}"
export KUBE_CONTEXT="${KUBE_CONTEXT}"
STATE_EOF
fi
