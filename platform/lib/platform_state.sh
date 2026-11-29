#!/usr/bin/env bash
###############################################################################
# platform/lib/platform_state.sh -- is the platform for $SCOPE up?  READ ONLY.
# runshore-platform-gate-v1. Every workspace (CUSTOMER, INHOUSE, DEMO) is blocked
# in the UI until this says ready: RunShore's own platform must be deployed first.
#
#   SCOPE=kubernetes|aws|azure|gcp bash platform/lib/platform_state.sh
#
# The scope's cluster comes from shared/config/scopes.json through
# shared/env/resolve_scope.sh (RESOLVE_SCOPE_READONLY=1: it does not rewrite
# shared/env/state.env). Ready = that kubectl context exists on this machine,
# its cluster answers, and at least one node is Ready. Nothing is changed.
# Output (read by the backend, GET /api/v1/environment/state/:scope):
#   STATE=ready|down  CONTEXT=<kubectl context>  NODES=<ready>/<total>  REASON=<text>
###############################################################################
set -u
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
out() { printf 'STATE=%s\nCONTEXT=%s\nNODES=%s\nREASON=%s\n' "$1" "$2" "$3" "$4"; exit 0; }

[ -n "${SCOPE:-}" ] || out down "" "" "no scope was given"
command -v kubectl >/dev/null 2>&1 || out down "" "" "kubectl is not installed on this machine"
# shellcheck source=/dev/null
if ! RESOLVE_SCOPE_READONLY=1 . "$R/shared/env/resolve_scope.sh" 2>/dev/null; then
  out down "" "" "scope $SCOPE could not be resolved (shared/config/scopes.json, jq)"
fi
CTX="${KUBE_CONTEXT:-}"
[ -n "$CTX" ] || out down "" "" "scope $SCOPE has no Kubernetes cluster"
kubectl config get-contexts -o name 2>/dev/null | grep -qxF "$CTX" \
  || out down "$CTX" "" "there is no $CTX cluster on this machine yet: Deploy the platform"
N="$(kubectl --context "$CTX" get nodes --request-timeout=8s \
      -o jsonpath='{range .items[*]}{range .status.conditions[?(@.type=="Ready")]}{.status}{"\n"}{end}{end}' 2>/dev/null)" \
  || out down "$CTX" "" "the $CTX cluster does not answer (stopped?): Deploy the platform"
TOTAL="$(printf '%s\n' "$N" | grep -c .)"; READY="$(printf '%s\n' "$N" | grep -cx True)"
[ "$TOTAL" -gt 0 ] || out down "$CTX" "0/0" "the $CTX cluster has no nodes"
[ "$READY" -gt 0 ] || out down "$CTX" "0/$TOTAL" "no node of the $CTX cluster is Ready yet"
out ready "$CTX" "$READY/$TOTAL" "the $CTX cluster answers ($READY of $TOTAL nodes Ready)"
