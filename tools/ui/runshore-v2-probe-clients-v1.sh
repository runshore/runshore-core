#!/usr/bin/env bash
# =============================================================================
# runshore-v2-probe-clients-v1.sh
# RUN ON: Mac (any Terminal). READ ONLY: changes nothing anywhere.
# Reaches the Windows laptop's WSL over ssh only to LIST what is installed
# (no sudo, no database login).
#
# Answers, for the shared customer-database connection check:
#   1. Which database clients exist in each PMM pod (mysql, psql, mongosh/mongo,
#      isql/tsql) -- where RunShore can run checks inside the cluster.
#   2. Which exist on this Mac.
#   3. Which New Relic / Splunk pods run in the cluster (future collectors).
#   4. Which customer test databases the laptop offers (listening ports and
#      installed engines) for PostgreSQL, MongoDB and SAP ASE.
#   5. The customer databases RunShore knows (no passwords).
# Every command is shown before it runs. Output copied to the clipboard.
# =============================================================================
set -uo pipefail
REPO="${RUNSHORE_REPO:-$HOME/runshore-v2}"
TS="$(date +%Y%m%d-%H%M%S)"
LOGDIR="$REPO/logs/ui-changes"; LOG="$LOGDIR/probe-clients-$TS.log"
mkdir -p "$LOGDIR"
exec > >(tee "$LOG") 2>&1
run()  { echo "+ $*"; "$@" 2>&1 | sed 's/^/    /'; }
step() { echo; echo "=== $* ==="; }
finish() { echo; echo "Log: $LOG"; if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi; }
trap finish EXIT
CLIENTS="mysql psql mongosh mongo isql tsql sqlcmd"

step "0. Kubernetes context"
run kubectl config current-context

step "1. Database clients inside the cluster's monitoring pods"
for ns in pmm newrelic splunk splunk-operator; do
  pods="$(kubectl get pods -n "$ns" --field-selector=status.phase=Running -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null)"
  [ -n "$pods" ] || { echo "+ kubectl get pods -n $ns   -> no running pods"; continue; }
  echo "+ kubectl get pods -n $ns --field-selector=status.phase=Running"
  printf '%s\n' "$pods" | sed 's/^/    /'
  for p in $pods; do
    for c in $(kubectl get pod "$p" -n "$ns" -o jsonpath='{.spec.containers[*].name}' 2>/dev/null); do
      echo "+ kubectl exec -n $ns $p -c $c -- sh -c 'for t in $CLIENTS bash timeout; do command -v \$t; done'"
      kubectl exec -n "$ns" "$p" -c "$c" -- sh -c "for t in $CLIENTS bash timeout; do command -v \$t; done" 2>/dev/null | sed 's/^/    /' || echo "    (cannot exec)"
    done
  done
done

step "2. Database clients on this Mac"
for t in $CLIENTS; do
  printf '+ command -v %s   -> ' "$t"; command -v "$t" || echo "(none)"
done
for d in /usr/local/opt/mysql-client@8.0/bin /usr/local/opt/libpq/bin /opt/homebrew/opt/libpq/bin; do [ -d "$d" ] && echo "+ ls $d   -> $(ls "$d" | tr '\n' ' ' | cut -c1-120)"; done
echo "+ ls ~/.my.cnf   (a [client] password here would override RunShore's)"
if [ -f "$HOME/.my.cnf" ]; then echo "    present; sections and key NAMES only:"; grep -E '^\[|^[a-z_-]+ *=' "$HOME/.my.cnf" | sed -E 's/=.*/= <hidden>/; s/^/      /'; else echo "    not present"; fi

step "3. Customer databases RunShore knows (no passwords)"
echo "+ python3 (read shared/runtime/observe/customer-databases.json, names/engines/addresses only)"
python3 - "$REPO/shared/runtime/observe/customer-databases.json" <<'PY' 2>&1 | sed 's/^/    /'
import json, sys
try: d = json.load(open(sys.argv[1]))
except Exception as e: print("cannot read:", e); sys.exit(0)
for x in (d if isinstance(d, list) else d.get("databases", [])):
    print(f"{x.get('name')}: {x.get('engine')} {x.get('host')}:{x.get('port')} owner={x.get('owner')} registered={x.get('registered')} last={x.get('lastResult')}")
PY

step "4. Test databases on the Windows laptop (WSL, read only, no sudo)"
L="$REPO/local/machines.env"; [ -f "$L" ] && . "$L"
WUSER="${RS_WIN_USER:-}"
if [ -z "$WUSER" ]; then
  echo "RS_WIN_USER not set in local/machines.env: skipped."
elif ! ssh -o ConnectTimeout=8 runshore-laptop echo ok >/dev/null 2>&1; then
  echo "+ ssh runshore-laptop echo ok   -> not reachable (asleep/offline?): skipped."
else
  REMOTE="$(printf '%s\n' \
    'echo "--- listening TCP ports (database-like): ss -ltn"' \
    'ss -ltn 2>/dev/null | awk "NR>1{print \$4}" | grep -E ":(3306|3307|5432|5433|27017|27018|5000|1433)$" | sort -u' \
    'echo "--- engines installed (dpkg)"' \
    'dpkg -l 2>/dev/null | awk "/^ii/{print \$2, \$3}" | grep -E "^(mysql-server|postgresql-[0-9]+ |postgresql |mongodb-org-server|mongod|percona)" ' \
    'echo "--- services running (systemctl, database-like)"' \
    'systemctl list-units --type=service --state=running --no-legend 2>/dev/null | grep -Ei "mysql|postgres|mongo|sybase|ase" | awk "{print \$1}"' \
    'echo "--- docker containers (if docker is present)"' \
    'command -v docker >/dev/null && docker ps --format "{{.Names}} {{.Image}} {{.Ports}}" 2>/dev/null | grep -Ei "mysql|postgres|mongo|sybase|ase" || echo "(none or no docker)"' \
    'echo "--- Windows port proxy forwards (netsh, read)"' \
    'netsh.exe interface portproxy show v4tov4 2>/dev/null | tr -d "\r" | grep -E "[0-9]" || echo "(none)"' \
    'echo "--- end"' | base64 | tr -d '\n')"
  echo "+ ssh -t runshore-laptop wsl.exe -d RunShore-Ubuntu-24.04 --user $WUSER --exec /bin/bash -lc \"<read-only listing, base64>\""
  ssh -t runshore-laptop wsl.exe -d RunShore-Ubuntu-24.04 --user "$WUSER" --exec /bin/bash -lc "\"echo $REMOTE | base64 -d | bash\"" 2>&1 | tr -d '\r' | sed 's/^/    /'
fi

echo
echo "RESULT: probe finished. Nothing was changed. Send me this output."
