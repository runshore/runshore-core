#!/usr/bin/env bash
# RunShore - show the New Relic nri-db collector log for a customer Sybase DB (read-only). Run on: Mac.
# Usage: bash runshore-customer-nridb-logs.sh [name]   (default spring-sybase). Secrets are masked.
set -u
NAME="${1:-spring-sybase}"
NS=newrelic
DEP="customer-${NAME}-nridb"
REPO="$HOME/runshore-v2"
LOG="$REPO/logs/environments/nridb-logs-${NAME}-$(date +%Y%m%d-%H%M%S).log"
mkdir -p "$(dirname "$LOG")"
exec > >(tee "$LOG") 2>&1
mask() { sed -E 's/((password|PASSWORD|Password|key|KEY|Key|secret|SECRET)"?[=: ]+"?)[^ ,"]+/\1***/g'; }

echo "== 1. collector pod"
echo "+ kubectl -n $NS get pods -l app=$DEP -o wide  (falls back to name match)"
kubectl -n $NS get pods -o wide 2>&1 | grep -E "NAME|$DEP"

echo
echo "== 2. config the collector uses (keys only, values hidden)"
echo "+ kubectl -n $NS get secret ${DEP}-config -o json | list file names"
kubectl -n $NS get secret "${DEP}-config" -o json 2>/dev/null | python3 -c 'import json,sys,base64
d=json.load(sys.stdin).get("data",{})
for f,v in d.items():
  print("file:",f)
  try:
    j=json.loads(base64.b64decode(v))
    def walk(o,p=""):
      if isinstance(o,dict):
        for k,x in o.items(): walk(x,p+"."+k if p else k)
      elif isinstance(o,list):
        for i,x in enumerate(o): walk(x,p+"[%d]"%i)
      else:
        s=str(o); hide=any(w in p.lower() for w in ("pass","key","secret","license"))
        print("  ",p,"=", "***" if hide else s)
    walk(j)
  except Exception as e: print("   (not JSON)")'

echo
echo "== 3. last 80 log lines (secrets masked)"
echo "+ kubectl -n $NS logs deployment/$DEP --tail=80"
kubectl -n $NS logs "deployment/$DEP" --tail=80 2>&1 | mask

echo
echo "== 4. error lines in the last 30 minutes"
echo "+ kubectl -n $NS logs deployment/$DEP --since=30m | grep -iE 'exception|error|login|denied|permission|mon_role|monitoring'"
kubectl -n $NS logs "deployment/$DEP" --since=30m 2>&1 | grep -iE 'exception|error|login|denied|permission|mon_role|monitoring' | grep -viE 'error_?count|errors?=0' | sort | uniq -c | sort -rn | head -15 | mask

echo
echo "Log: $LOG"
command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(output copied to clipboard)"
