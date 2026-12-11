#!/usr/bin/env python3
"""cdb-pmm-optional-v1: Test, Discover and Activity for customer databases use no observability tool.
PMM, New Relic and Splunk stay optional: each is registered from the Observability column (as in DEMO).
Register, Unregister and Monitor for PMM are unchanged. MySQL, PostgreSQL and MongoDB (consistency rule).
Usage: python3 edits.py <repo-root>. Each edit: skipped if applied, applied only if its anchor occurs once, else FAIL."""
import sys
from pathlib import Path
root = Path(sys.argv[1]); out = []
M = "runshore-cdb-pmm-optional-v1"

def edit(rel, tag, old, new):
    p = root / rel; t = p.read_text()
    if new in t:
        out.append(f"  SKIP  {rel}: {tag.split(':')[-1]} already applied"); return
    n = t.count(old)
    if n != 1:
        print(f"  FAIL  {rel}: anchor found {n} times:\n{old}"); sys.exit(1)
    p.write_text(t.replace(old, new)); out.append(f"  OK    {rel}: {tag.split(':')[-1]}")

for e in ("mysql", "postgresql", "mongodb"):
    f = f"observability/pmm/registration/remote/{e}/customer_db.sh"
    old = 'show "kubectl get pods -n $NS -l app.kubernetes.io/component=pmm-server"\n'
    edit(f, M + ":lookup",
         old,
         f'# {M}: Test, Discover and Activity use no observability tool. PMM, New Relic and Splunk stay\n'
         '# optional: each is registered from the Observability column. Only register/unregister/monitor look for PMM.\n'
         'case "$ACTION" in test|discover|activity) NO_PMM=1; POD=""\n'
         '  pass "$ACTION uses no observability tool (PMM, New Relic and Splunk are optional: Observability column)";; esac\n'
         '[ -n "${NO_PMM:-}" ] || ' + old)
    edit(f, M + ":pod",
         'POD="$(kubectl get pods -n "$NS" -l app.kubernetes.io/component=pmm-server',
         '[ -n "${NO_PMM:-}" ] || POD="$(kubectl get pods -n "$NS" -l app.kubernetes.io/component=pmm-server')
    edit(f, M + ":notrunning",
         'if [ -z "$POD" ]; then  # runshore-cdb-no-pmm',
         'if [ -z "$POD" ] && [ -z "${NO_PMM:-}" ]; then  # runshore-cdb-no-pmm (' + M + ':notrunning)')
    old = "show \"kubectl exec $POD -c $PMM_CTR -- bash -c '</dev/tcp/$HOST/$CDB_PORT'   (TCP from inside RunShore's cluster)\""
    edit(f, M + ":netshow", old, '[ -n "${NO_PMM:-}" ] || ' + old + '  # ' + M + ':netshow')
    edit(f, M + ":netwarn",
         'warn "Network: in-cluster check skipped (PMM is not running)"',
         'echo "  network: checked below, from the place that runs the login check"  # ' + M + ':netwarn')

H = "observability/lib/customer_db_where.sh"
old = "  show \"kubectl exec $POD -c $PMM_CTR -- sh -c 'command -v $client'   (is there a $client client in the server pod?)\""
edit(H, M + ":show", old, '  [ -n "${NO_PMM:-}" ] || ' + old[2:] + '  # ' + M + ':show')
edit(H, M + ":serverpod",
     '  if _cdb_has "$NS" "$POD" "$PMM_CTR" "$client"; then',
     '  if [ -z "${NO_PMM:-}" ] && _cdb_has "$NS" "$POD" "$PMM_CTR" "$client"; then  # ' + M + ':serverpod')
edit(H, M + ":namespaces",
     '    for ns in "$NS" ${CDB_EXTRA_NAMESPACES:-}; do',
     '    for ns in $([ -n "${NO_PMM:-}" ] || printf %s "$NS") ${CDB_EXTRA_NAMESPACES:-}; do  # ' + M + ':namespaces (no PMM namespace)')

U = "ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx"
edit(U, M,
     "checks the account cannot change data, then registers it with PMM (query examples off, so real values are not kept).",
     "checks the account cannot change data and reads what it holds. Test uses no observability tool: register it with PMM, New Relic or Splunk from the Observability column only if you want them (PMM keeps query examples off, so real values are not kept).")
print("\n".join(out)); print("EDITS=OK")
