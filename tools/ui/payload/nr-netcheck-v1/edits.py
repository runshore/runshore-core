#!/usr/bin/env python3
"""nr-netcheck-v1 (12 Dec 2026): New Relic's network check for customer databases (all engines share it).
It probed from the FIRST New Relic pod by name: the control-plane pod, which uses the host network and on K3s
restarts every few minutes (410 restarts in 44 h). When its exec failed, the empty answer read as
"cannot reach" and Register stopped, although the database was reachable (diagnostic 05:41: exit=0).
Now: probe from the pod that runs the database integrations (the kubelet DaemonSet, NR_DS), try each of its
containers, retry once; only a real "closed" is a FAIL, a check that could not run is a WARN.
Usage: python3 edits.py <repo-root>."""
import sys
from pathlib import Path
root = Path(sys.argv[1]); out = []
F = "observability/newrelic/registration/remote/lib/nr_customer.sh"
OLD = '''nr_net_check() {
  local pod ctr r
  pod="$(K get pods -n "$NR_NS" -l app.kubernetes.io/name=newrelic-infrastructure --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"
  [ -n "$pod" ] || pod="$(K get pods -n "$NR_NS" --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"
  [ -n "$pod" ] || { fail "no running New Relic pod to test the network from"; return; }
  ctr="$(K get pod "$pod" -n "$NR_NS" -o jsonpath='{.spec.containers[0].name}' 2>/dev/null)"
  show "kubectl exec -n $NR_NS $pod -c $ctr -- (bash /dev/tcp or nc) $HOST:$CDB_PORT"
  r="$(K exec -n "$NR_NS" "$pod" -c "$ctr" -- sh -c "if command -v bash >/dev/null 2>&1; then timeout 6 bash -c '</dev/tcp/$HOST/$CDB_PORT' && echo open || echo closed; elif command -v nc >/dev/null 2>&1; then nc -z -w 6 $HOST $CDB_PORT && echo open || echo closed; else echo untested; fi" 2>/dev/null | tail -1)"
  case "$r" in
    open)     pass "Network: New Relic's pods reach $HOST:$CDB_PORT" ;;
    untested) warn "Network: no bash or nc in $pod to test $HOST:$CDB_PORT; the collector will show it" ;;
    *)        fail "Network: New Relic's pods cannot reach $HOST:$CDB_PORT (firewall, port forward or the database is down)" ;;
  esac
}
'''
NEW = '''nr_net_check() {
  # runshore-nr-netcheck-v1: probe from the pod that runs the database integrations (the kubelet DaemonSet,
  # NR_DS), not the first New Relic pod by name (the control-plane pod: host network, restarts every few
  # minutes on K3s, so its exec sometimes failed and read as "cannot reach"). Each container is tried, with
  # one retry; only a real "closed" is a FAIL. A check that could not run at all is a WARN.
  local pod ctr r="" try
  pod="$(K get pods -n "$NR_NS" --field-selector=status.phase=Running -o name 2>/dev/null | sed -n "s|^pod/\\(${NR_DS}-[a-z0-9]*\\)$|\\1|p" | head -1)"
  [ -n "$pod" ] || pod="$(K get pods -n "$NR_NS" -l app.kubernetes.io/name=newrelic-infrastructure --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"
  [ -n "$pod" ] || { fail "no running New Relic pod to test the network from"; return; }
  for ctr in $(K get pod "$pod" -n "$NR_NS" -o jsonpath='{.spec.containers[*].name}' 2>/dev/null); do
    for try in 1 2; do
      show "kubectl exec -n $NR_NS $pod -c $ctr -- (bash /dev/tcp or nc) $HOST:$CDB_PORT"
      r="$(K exec -n "$NR_NS" "$pod" -c "$ctr" -- sh -c "if command -v bash >/dev/null 2>&1; then timeout 6 bash -c '</dev/tcp/$HOST/$CDB_PORT' && echo open || echo closed; elif command -v nc >/dev/null 2>&1; then nc -z -w 6 $HOST $CDB_PORT && echo open || echo closed; else echo untested; fi" 2>/dev/null | tail -1)"
      case "$r" in open|closed|untested) break ;; esac
      [ "$try" = 1 ] && sleep 3
    done
    case "$r" in open|closed) break ;; esac
  done
  case "$r" in
    open)     pass "Network: New Relic's pods reach $HOST:$CDB_PORT (from $pod)" ;;
    closed)   fail "Network: New Relic's pods cannot reach $HOST:$CDB_PORT (firewall, port forward or the database is down)" ;;
    untested) warn "Network: no bash or nc in $pod to test $HOST:$CDB_PORT; the collector will show it" ;;
    *)        warn "Network: the check could not run inside $pod (kubectl exec gave no answer, twice); the collector will show whether it connects" ;;
  esac
}
'''
p = root / F; t = p.read_text()
if NEW in t: out.append(f"  SKIP  {F}: already applied")
elif t.count(OLD) != 1: print(f"  FAIL  {F}: nr_net_check not found as expected ({t.count(OLD)} times)"); sys.exit(1)
else: p.write_text(t.replace(OLD, NEW, 1)); out.append(f"  OK    {F}: nr_net_check probes from {{NR_DS}}, retries, WARN when it cannot run")
print("\n".join(out))
