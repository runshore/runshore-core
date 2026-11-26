#!/usr/bin/env bash
# platform/lib/failover_evidence.sh  (dbplat-failover-evidence)
# What the cluster and its operator did, written into a failed FAILOVER test's own log,
# so the reason survives a DESTROY. Read only; never prints secrets.
#   bash platform/lib/failover_evidence.sh <mysql|postgres|mongodb> <namespace> <cluster>
# Every line starts with "    | " so the results list never reads it as a test step or verdict.
set -uo pipefail
DB="${1:?database}"; NS="${2:?namespace}"; CL="${3:?cluster}"
K="kubectl --request-timeout=15s"
since="${FAILOVER_EVIDENCE_SINCE:-20m}"
# lines start with "    | " and never carry the words the results list reads as a verdict
out() { sed -e 's/TEST PASSED/test passed/g; s/TEST FAILED/test failed/g; s/SCORECARD/scorecard/g' -e 's/^/    | /'; }
hdr() { echo "--- $* ---"; }
echo
echo "    | ===== FAILOVER EVIDENCE ($DB, namespace $NS, $(date -u +%H:%M:%SZ)) ====="
{
case "$DB" in
  postgres)
    hdr "CNPG cluster status"
    $K get cluster.postgresql.cnpg.io "$CL" -n "$NS" -o jsonpath='currentPrimary={.status.currentPrimary} targetPrimary={.status.targetPrimary} phase={.status.phase} reason={.status.phaseReason}{"\n"}failoverDelay={.spec.failoverDelay} switchoverDelay={.spec.switchoverDelay} readyInstances={.status.readyInstances}/{.status.instances}{"\n"}{range .status.conditions[*]}{.type}={.status} {.reason} {.message}{"\n"}{end}' 2>&1
    hdr "Pods and roles"
    $K get pods -n "$NS" -l cnpg.io/cluster="$CL" -L cnpg.io/instanceRole -o wide 2>&1
    OPS='cnpg|cloudnative-pg'; INST="promot|primary|replica|demot|pg_rewind|timeline|fenc|failover"; SEL="cnpg.io/cluster=$CL"
    ;;
  mysql)
    hdr "PXC cluster status"
    $K get pxc "$CL" -n "$NS" -o jsonpath='state={.status.state} ready={.status.ready}/{.status.size} pxc={.status.pxc.status} ({.status.pxc.ready}/{.status.pxc.size}) haproxy={.status.haproxy.status}{"\n"}{range .status.conditions[*]}{.type}={.status} {.reason} {.message}{"\n"}{end}{.status.messages}{"\n"}' 2>&1
    hdr "Pods"
    $K get pods -n "$NS" -o wide 2>&1 | grep -E "NAME|$CL" 
    OPS='pxc-operator|percona-xtradb'; INST="wsrep|primary|non-primary|joiner|donor|SST|IST|crash|recover"; SEL="app.kubernetes.io/instance=$CL,app.kubernetes.io/component=pxc"
    ;;
  mongodb)
    hdr "PSMDB cluster status"
    $K get psmdb "$CL" -n "$NS" -o jsonpath='state={.status.state} ready={.status.ready}/{.status.size}{"\n"}{range .status.replsets.*}replset ready={.ready}/{.size} status={.status}{"\n"}{end}{range .status.conditions[*]}{.type}={.status} {.reason} {.message}{"\n"}{end}' 2>&1
    hdr "Pods"
    $K get pods -n "$NS" -o wide 2>&1 | grep -E "NAME|$CL"
    OPS='psmdb-operator|percona-server-mongodb'; INST="PRIMARY|SECONDARY|election|stepdown|stepDown|Transition"; SEL="app.kubernetes.io/instance=$CL,app.kubernetes.io/component=mongod"
    ;;
  *) echo "unknown database $DB"; exit 0 ;;
esac
hdr "Operator log (last $since): failover lines"
op="$($K get deploy -A --no-headers 2>/dev/null | awk -v re="$OPS" '$2 ~ re {print $1 "/" $2; exit}')"
if [ -n "$op" ]; then
  echo "operator: $op"
  $K logs -n "${op%%/*}" "deploy/${op#*/}" --since="$since" 2>&1 |
    grep -iE 'failover|promot|switchover|primary|elect|fenc|error|fail' | grep -viE 'password|secret|token' | cut -c1-240 | tail -25
else echo "operator deployment not found"; fi
hdr "Database pod logs (last $since): role changes"
for p in $($K get pods -n "$NS" -l "$SEL" -o name 2>/dev/null); do
  echo "$p:"
  $K logs -n "$NS" "$p" --all-containers --since="$since" 2>/dev/null | grep -E "$INST" | grep -viE 'password|secret|token' | cut -c1-200 | tail -6
done
hdr "Events (newest last)"
$K get events -n "$NS" --sort-by=.lastTimestamp 2>&1 | tail -15 | cut -c1-220
} | out
echo "    | ===== END OF FAILOVER EVIDENCE ====="
exit 0
