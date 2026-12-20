#!/usr/bin/env bash
# =============================================================================
# runshore-v2-cdb-splunk-diag-v1.sh
# RUN ON: Mac. Read only. Why Splunk will not register the customer databases:
#   1. Is Splunk running in minikube (pods in its namespace)?
#   2. Runs RunShore's Splunk Test for each customer database and prints every CHECK line.
# Changes nothing. Output copied with pbcopy.
# =============================================================================
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/cdb-splunk-diag-v1-$TS.log"; mkdir -p "$(dirname "$LOG")"
exec > >(tee "$LOG") 2>&1
API=http://127.0.0.1:8080/api/v1/observe/customer-databases

echo "=== 1. Splunk in minikube ==="
echo "+ kubectl get pods -A | grep -i splunk"
kubectl get pods -A 2>&1 | grep -i splunk || echo "  no Splunk pods found"

echo; echo "=== 2. Splunk Test for each customer database ==="
for db in wordpress-mysql django-pg idurar-mongodb spring-ase; do
  echo; echo "+ curl -X POST $API/$db/test?tool=splunk"
  curl -s -m 200 -X POST "$API/$db/test?tool=splunk" | python3 -c '
import json,sys
raw=sys.stdin.read()
try: d=json.loads(raw)
except Exception: print("  not JSON:", raw[:400]); sys.exit()
for c in d.get("checks") or []: print("  ", c.get("status","?"), c.get("text",""))
for k in ("error","message","result","output","detail"):
    v=d.get(k)
    if isinstance(v,str) and v: print("  ["+k+"]", v[-1500:])
'
done

echo; echo "Log: ${LOG#$REPO/}"
sleep 1; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(Output copied to clipboard.)"
