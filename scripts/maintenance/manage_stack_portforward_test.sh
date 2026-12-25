#!/usr/bin/env bash
# Test: manage-stack.sh stops ONLY a kubectl port-forward to svc/tei-embeddings.
# Safe on a dev machine: it loads three functions from manage-stack.sh and never runs `stop`
# (which would also clean ports 8080/9999). It starts harmless fake processes and removes them.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="${ROOT}/scripts/runtime/manage-stack.sh"
W="$(mktemp -d "${TMPDIR:-/tmp}/pf-test.XXXXXX")"
PIDS=""
cleanup() { [ -n "$PIDS" ] && kill $PIDS 2>/dev/null; rm -rf "${W:?}"; }
trap cleanup EXIT
fails=0
ok()  { printf 'PASS %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fails=$((fails+1)); }

# Fake port-forwards: harmless "sleep 300" whose argv0 is "<dir>/kubectl <args>", so ps shows an
# executable called kubectl with the real port-forward text in its command line.
start_fake() { ( exec -a "$W/kubectl $*" sleep 300 ) >/dev/null 2>&1 & LAST=$!; PIDS="$PIDS $LAST"; }

eval "$(sed -n '/^terminate_pid_list()/,/^}/p; /^kubectl_portforward_lines()/,/^}/p; /^stop_tei_portforward()/,/^}/p; /^report_other_portforwards()/,/^}/p' "$SRC")"
type stop_tei_portforward >/dev/null 2>&1 || { echo "FAIL functions not found in $SRC"; exit 1; }

start_fake --context k3s -n runshore-ai port-forward svc/tei-embeddings 18080:80; TEI="$LAST"
start_fake port-forward svc/monitoring-service 18443:443; PMM="$LAST"
sleep 1

out="$(stop_tei_portforward 2>&1)"; sleep 1
kill -0 "$TEI" 2>/dev/null && bad "TEI port-forward still running" || ok "TEI port-forward stopped"
kill -0 "$PMM" 2>/dev/null && ok "PMM port-forward left running" || bad "PMM port-forward was stopped"
printf '%s' "$out" | grep -q 'TEI port-forward' && ok "stop message printed" || bad "no stop message"

rep="$(report_other_portforwards 2>&1)"
printf '%s' "$rep" | grep -q 'monitoring-service' && ok "other port-forward listed" || bad "other port-forward not listed"
printf '%s' "$rep" | grep -q 'tei-embeddings' && bad "report lists TEI" || ok "report does not list TEI"

out2="$(stop_tei_portforward 2>&1)"; [ -z "$out2" ] && ok "silent when nothing to stop" || bad "output when nothing to stop"

[ "$fails" -eq 0 ] && { echo "RESULT: PASS"; exit 0; } || { echo "RESULT: FAIL ($fails)"; exit 1; }
