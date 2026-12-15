#!/usr/bin/env bash
# observability/pmm/registration/remote/sybase/customer_db.sh
# Test (and the other adapter actions) for a CUSTOMER-OWNED SAP ASE. Called by the RunShore backend.
# Same actions and output protocol as remote/mysql|postgresql|mongodb/customer_db.sh (the adapter
# contract). Read-only: it never writes to the customer database.
#
# PMM does not support SAP ASE: Sybase databases are monitored by New Relic and Splunk only. So
# register / unregister / monitor here say what applies; New Relic and Splunk registration for customer
# databases is built separately. discover and activity are not available for ASE yet.
#
# Usage: customer_db.sh test|register|unregister|discover|activity|monitor
# Input (environment, set by the backend):
#   CDB_NAME CDB_CUSTOMER CDB_LOCATION(this|another) CDB_HOST CDB_PORT CDB_USER
#   CDB_SECRET_FILE   file with CUSTOMER_DB_PASS_B64=<base64 password> (mode 600)
# Output protocol: CHECK PASS|WARN|FAIL <text>, ADDRESS <host:port>, RESULT=OK|FAIL, MONITOR_JSON {...}
# Client: FreeTDS tsql (TDS 5.0). The password reaches tsql on stdin ("-P -"), never on a command line.
# Monitoring account (version 1's New Relic registration): mon_role only. sa_role, sso_role and
# oper_role are refused.
set -u
ACTION="${1:-}"
case "$ACTION" in test|register|unregister|discover|activity|monitor) ;; *) echo "usage: $0 test|register|unregister|discover|activity|monitor"; echo "RESULT=FAIL"; exit 2;; esac
R="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
FAILS=0
pass() { echo "CHECK PASS $*"; }
warn() { echo "CHECK WARN $*"; }
fail() { echo "CHECK FAIL $*"; FAILS=$((FAILS+1)); }
show() { echo "  + $*"; }
finish() { [ "$FAILS" -eq 0 ] && echo "RESULT=OK" || echo "RESULT=FAIL"; exit 0; }
. "$R/observability/lib/customer_db_where.sh"   # runshore-cdb-where-v1: shared "where the check runs"

case "$ACTION" in
  discover|activity)
    fail "$ACTION is not available for Sybase ASE yet (MySQL and PostgreSQL only)."; finish;;
  register)
    fail "PMM does not support Sybase ASE. Sybase registers with New Relic and Splunk; registration for customer databases is not built yet."; finish;;
  unregister)
    pass "Not registered in PMM (PMM does not support Sybase ASE): nothing to remove."; finish;;
  monitor)
    warn "PMM does not monitor Sybase ASE. New Relic and Splunk monitoring for customer databases is not built yet."
    echo 'MONITOR_JSON {"registered":false,"agents":[],"up":null,"last_sample":null}'; finish;;
esac

for v in CDB_NAME CDB_CUSTOMER CDB_LOCATION CDB_PORT CDB_USER CDB_SECRET_FILE; do
  [ -n "${!v:-}" ] || { fail "missing input $v"; finish; }
done
[[ "$CDB_NAME" =~ ^[a-z0-9][a-z0-9-]{1,40}$ ]] || { fail "invalid name"; finish; }
[[ "$CDB_PORT" =~ ^[0-9]{1,5}$ ]] || { fail "invalid port"; finish; }
[[ "$CDB_USER" =~ ^[A-Za-z0-9_]{1,30}$ ]] || { fail "invalid account name (ASE logins: letters, digits, underscore)"; finish; }

# ---- address --------------------------------------------------------------------------
if [ "$CDB_LOCATION" = this ]; then
  show "kubectl get nodes (InternalIP of this machine)"
  HOST="$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}' 2>/dev/null)"
  [ -n "$HOST" ] || { fail "cannot work out this machine's address from Kubernetes"; finish; }
  pass "This machine is $HOST as seen from RunShore's cluster"
else
  HOST="${CDB_HOST:-}"
  [[ "$HOST" =~ ^[A-Za-z0-9.:-]{1,253}$ ]] || { fail "invalid host"; finish; }
fi
echo "ADDRESS $HOST:$CDB_PORT"
cdb_read_password "$CDB_SECRET_FILE" || finish

# ---- 1. network from inside RunShore's cluster (where New Relic and Splunk collectors run) ----
# Pick a running pod that has bash: PMM's server first (as the other engines do), then New Relic's own
# agents, then any other observability pod. A pod without bash (e.g. the nri-db collector) is skipped,
# so it is never reported as a network failure.
show "kubectl get pods -A (a running observability pod that has bash; PMM first, then New Relic's agents)"
CNS=""; CPOD=""
while read -r _ns _pod; do
  [ -n "${_pod:-}" ] || continue
  if kubectl exec -n "$_ns" "$_pod" -- bash -c 'command -v timeout' >/dev/null 2>&1; then CNS="$_ns"; CPOD="$_pod"; break; fi
done < <(kubectl get pods -A --field-selector=status.phase=Running -o jsonpath='{range .items[*]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' 2>/dev/null \
  | grep -E '^(pmm|newrelic|splunk|observability) ' \
  | awk '{r=4} $1=="pmm"{r=1} $1=="newrelic" && $2 ~ /^newrelic-bundle-/{r=2} $1=="newrelic" && $2 !~ /^newrelic-bundle-/{r=3} {print r" "$0}' \
  | sort -s -n -k1,1 | cut -d" " -f2- | head -8)
if [ -n "${CPOD:-}" ]; then
  show "kubectl exec -n $CNS $CPOD -- bash -c '</dev/tcp/$HOST/$CDB_PORT'   (TCP from inside RunShore's cluster)"
  if kubectl exec -n "$CNS" "$CPOD" -- bash -c "timeout 5 bash -c '</dev/tcp/$HOST/$CDB_PORT'" >/dev/null 2>&1; then
    pass "Network: RunShore's cluster reaches $HOST:$CDB_PORT"
  else
    fail "Network: RunShore's cluster cannot reach $HOST:$CDB_PORT (ASE not listening on that address, or a firewall/port forward is missing)"; finish
  fi
else
  warn "Network from inside RunShore's cluster not checked: no running observability pod has bash"
fi

# ---- 2. login, rights, monitoring, TLS: one read-only tsql session --------------------------
# Where the login check runs (shared helper): a pod with tsql if any, otherwise this host (the Mac).
NS="${CNS:-pmm}"; POD="${CPOD:-none}"
PMM_CTR="$(kubectl get pod "$POD" -n "$NS" -o jsonpath='{.spec.containers[0].name}' 2>/dev/null)"; PMM_CTR="${PMM_CTR:-none}"
cdb_choose_place tsql "$HOST"
if [ -z "$CDB_PLACE" ]; then fail "No Sybase client here (FreeTDS tsql): install FreeTDS (brew install freetds)."; finish; fi
cdb_net_check "$HOST" "$CDB_PORT" || finish
SQL_HOST="$CDB_ADDR"
read -r -d '' SQL <<'SQL_EOF'
select 'RS_VERSION=' + @@version
go
select 'RS_ROLES=' + show_role()
go
select 'RS_MON=' + convert(varchar(10), value) from master..sysconfigures where name = 'enable monitoring'
go
select 'RS_SSL=' + convert(varchar(10), value) from master..sysconfigures where name = 'enable ssl'
go
exit
SQL_EOF
show "tsql -H $SQL_HOST -p $CDB_PORT -U $CDB_USER -P - -o q   (TDS 5.0, from $CDB_PLACE_TEXT; password on stdin, not shown; read-only: version, own roles, two settings)"
# The password is read on stdin into CDB_SYB_PWD by cdb_run, then fed to tsql's own stdin ("-P -"),
# followed by the read-only SQL.
OUT="$(cdb_run CDB_SYB_PWD sh -c '{ printf "%s\n" "$CDB_SYB_PWD"; printf "%s\n" "$1"; } | TDSVER=5.0 tsql -H "$2" -p "$3" -U "$4" -P - -o q' sh "$SQL" "$SQL_HOST" "$CDB_PORT" "$CDB_USER" 2>&1)"
val() { printf '%s\n' "$OUT" | sed -n "s/.*$1=//p" | head -1 | sed 's/[[:space:]]*$//'; }
VER="$(val RS_VERSION)"
if [ -z "$VER" ]; then
  case "$OUT" in
    *[Ll]ogin\ failed*|*[Aa]uthentication*|*"Login incorrect"*) fail "Login: $CDB_USER was refused (wrong password, or the login does not exist)"; warn "If the customer changed this account's password, enter the new one in RunShore: Actions > Change password (stored in RunShore only; the customer's systems are not changed).";; # runshore-cdb-password-v1
    *) fail "Login failed: $(cdb_reason "$OUT")";;
  esac
  finish
fi
pass "Login: $CDB_USER accepted ($(printf '%s' "$VER" | cut -d/ -f1-2))"
ROLES="$(val RS_ROLES)"
BAD=""; for r in sa_role sso_role oper_role replication_role sybase_ts_role; do case " $ROLES " in *" $r "*|*"$r"*) BAD="${BAD:+$BAD, }$r";; esac; done
if [ -n "$BAD" ]; then fail "Rights: $CDB_USER has $BAD. Use a login with mon_role only (version 1's monitoring login)."
elif printf '%s' "$ROLES" | grep -q mon_role; then pass "Rights: $CDB_USER has mon_role only (cannot change data or settings)"
else fail "Rights: $CDB_USER has no mon_role: monitoring tables (MDA) are not readable. Grant: sp_role \"grant\", mon_role, $CDB_USER"; fi
case "$(val RS_MON)" in
  1) pass "Monitoring is on (enable monitoring = 1): New Relic and Splunk can read the MDA tables";;
  0) warn "Monitoring is off (enable monitoring = 0): New Relic and Splunk will have little to read";;
  *) warn "The monitoring setting could not be read";;
esac
case "$(val RS_SSL)" in
  1) pass "TLS: ASE has SSL enabled (enable ssl = 1)";;
  *) warn "TLS: ASE does not have SSL enabled yet: this connection is not encrypted (the customer site's TLS step is pending)";;
esac
[ "$ACTION" = test ] && finish
finish
