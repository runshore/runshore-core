#!/usr/bin/env bash
# runshore-v2-newrelic-net-diagnose-20261212.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (limactl) by itself.
# HOW : bash "$(ls -t ~/Downloads/runshore-v2-newrelic-net-diagnose*.sh | head -1)"
#
# WHY : "Test New Relic" for wordpress-mysql said New Relic's pods cannot reach 192.168.0.120:3307,
#       yet RunShore's host and the pmm-client pod reach it. The test hides kubectl's errors and treats
#       ANY answer other than "open" as a failure (a failed exec, a missing 'timeout' command, a
#       crash-looping pod). This finds out which.
# WHAT: READ-ONLY. Changes nothing. No secrets read or shown.
#   1. New Relic's pods: state, restarts, node, host network?
#   2. The pod the test picks, and which tools it has (bash, nc, timeout).
#   3. The test's own probe again, ONCE, with errors shown (one TCP connect, as the test does).
#   4. Network policies that could block the newrelic namespace.
set -u
VM=runshore-linux; HOST=192.168.0.120; PORT=3307; NS=newrelic
MAC_REPO="${HOME}/runshore-v2-containerd"; TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/newrelic-net-diagnose-${TS}.log"; exec > >(tee "${LOG}") 2>&1
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit 0; }

echo "Running in the Lima VM ${VM} (read-only)..."
limactl shell "${VM}" -- bash -ls -- "${NS}" "${HOST}" "${PORT}" <<'LIMA' 2>&1 | tr -d '\r'
NS=$1; HOST=$2; PORT=$3
hdr() { printf '\n==== %s ====\n' "$*"; }; why() { printf '+ %s\n      # %s\n' "$1" "$2"; }
K() { kubectl --request-timeout=20s "$@"; }

hdr "1. New Relic's pods"
why "kubectl get pods -n $NS -o wide" "state, restarts and node of every New Relic pod"
K get pods -n "$NS" -o wide 2>&1 | sed 's/^/  /'

hdr "2. The pod the test picks (same selector as the test)"
why "kubectl get pods -n $NS -l app.kubernetes.io/name=newrelic-infrastructure --field-selector=status.phase=Running" "the test runs its probe in the first of these"
POD=$(K get pods -n "$NS" -l app.kubernetes.io/name=newrelic-infrastructure --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)
[ -n "$POD" ] || { echo "  (none with that label; the test falls back to the first running pod)"; POD=$(K get pods -n "$NS" --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null); }
CTR=$(K get pod "$POD" -n "$NS" -o jsonpath='{.spec.containers[0].name}' 2>/dev/null)
HN=$(K get pod "$POD" -n "$NS" -o jsonpath='{.spec.hostNetwork}' 2>/dev/null)
echo "  pod=${POD:-<none>}  container=${CTR:-<none>}  hostNetwork=${HN:-false}"
[ -n "$POD" ] || { echo "  No running New Relic pod: that alone explains the FAIL."; exit 0; }
why "kubectl exec -n $NS $POD -c $CTR -- sh -c 'command -v bash nc timeout'" "the test needs bash+timeout, or nc; a missing 'timeout' reads as 'closed'"
K exec -n "$NS" "$POD" -c "$CTR" -- sh -c 'for c in bash nc timeout; do printf "  %-8s %s\n" "$c" "$(command -v $c || echo MISSING)"; done' 2>&1 | sed 's/^/  /'

hdr "3. The test's probe once more, errors shown"
why "kubectl exec ... -- bash -c '</dev/tcp/$HOST/$PORT'" "same TCP-only check as the test; one connection, no login"
K exec -n "$NS" "$POD" -c "$CTR" -- sh -c "if command -v bash >/dev/null 2>&1; then timeout 6 bash -c '</dev/tcp/$HOST/$PORT'; echo \"exit=\$?\"; elif command -v nc >/dev/null 2>&1; then nc -z -w 6 $HOST $PORT; echo \"exit=\$?\"; else echo untested; fi" 2>&1 | sed 's/^/  /'
echo "  (exit=0 open; exit=124 timed out; exit=1 refused/unreachable; 'executable file not found' = tool missing)"

hdr "4. Network policies"
why "kubectl get networkpolicy -A" "a policy on the newrelic namespace can block egress that other namespaces have"
K get networkpolicy -A 2>&1 | sed 's/^/  /'
LIMA

echo; echo "==== RESULT ===="; echo "  Nothing was changed. Paste this back."
finish
