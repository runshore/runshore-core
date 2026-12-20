#!/usr/bin/env bash
# =============================================================================
# runshore-v2-observe-mysql-fix-v1.sh
# RUN ON: Mac (any Terminal). Reaches the Windows laptop (runshore-laptop, WSL)
#   itself, only if you agree, and only to READ the account's state.
#
# 1. Fix customer_db.sh (MySQL OBSERVE): the login check now runs where a mysql
#    client is -- PMM server pod, else the PMM client pod, else this Mac -- and
#    the network check is repeated from that same place. In a pod the password
#    goes in on stdin (never on a command line). macOS/GNU base64 both decode.
#    An "Access denied" says exactly what to check on the database.
#    Checked: file is the reviewed version (SHA-256), backup, bash -n, go test;
#    restored automatically if a check fails.
# 2. Test wordpress-mysql through the running Mac backend (POST .../test):
#    the real workflow, no restart needed (the backend runs the script per call).
# 3a. If MySQL still refuses the login: offer to READ the account on the laptop
#    (user, host, plugin, locked, expired -- never the password or its hash).
#    Needs your WSL sudo password once. Changes nothing there.
# 3b. If the Test passes: offer to Register with PMM (never --force), then show
#    PMM's own view of it (Monitor check).
# Nothing committed. Output logged and copied to the clipboard.
# =============================================================================
set -Eeuo pipefail
REPO="${RUNSHORE_REPO:-$HOME/runshore-v2}"
DB="${RS_DB:-wordpress-mysql}"
API="http://127.0.0.1:8080/api/v1/observe/customer-databases"
REL="observability/pmm/registration/remote/mysql/customer_db.sh"
F="$REPO/$REL"
ORIG_SHA="ea275e877e96bf06c85402f2aefe55e25ea4417bfecb3d60428bba8ddff0a00b"
NEW_SHA="23fc329a0c2f0031873d59da2e56d6495d5c396304dca340c0b3cd0d3aa1e976"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP="$REPO/logs/backups/observe-mysql-fix-$TS"
LOGDIR="$REPO/logs/ui-changes"; LOG="$LOGDIR/observe-mysql-fix-$TS.log"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs-obsfix.XXXXXX")"
APPLIED=0
mkdir -p "$LOGDIR"
exec > >(tee "$LOG") 2>&1
run()  { echo "+ $*"; "$@"; }
step() { echo; echo "=== $* ==="; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a; [ "$a" = "y" ]; }
sha()  { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -c1-64; else sha256sum "$1" | cut -c1-64; fi; }
finish() {
  local rc=$?
  if [ "$APPLIED" = "1" ] && [ "$rc" != "0" ]; then echo; echo "=== FAILED (exit $rc): restoring customer_db.sh ==="; cp -p "$BACKUP/customer_db.sh" "$F" && echo "Restored."; fi
  rm -rf "$WORK"; echo; echo "Log: $LOG"
  if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi
}
trap finish EXIT
# show an API answer: checks and message only (the API never returns passwords)
show_api() { python3 -c '
import json,sys
raw=sys.stdin.read()
try: d=json.loads(raw)
except Exception: print("  (not JSON) " + raw[:300]); sys.exit(0)
for c in d.get("checks") or []: print("  %-5s %s" % (c.get("status",""), c.get("text","")))
for k in ("message","error"):
    if d.get(k): print("  " + k + ": " + str(d[k]))
'; }
call() { curl -sS -m 180 -X POST "$API/$DB/$1" -H 'Content-Type: application/json'; }

cat > "$WORK/customer_db.sh" <<'RS_EOF_FILE'
#!/usr/bin/env bash
# observability/pmm/registration/remote/mysql/customer_db.sh
# OBSERVE mode: test, register or unregister a CUSTOMER-OWNED MySQL database with PMM.
# Called by the RunShore backend (OBSERVE > Connect). Read-only: it never writes to the
# customer database. Built from the Stage A test (tools/environments/runshore-customer-db-test.sh).
#
# Usage: customer_db.sh test|register|unregister|discover|activity|monitor
# Input (environment, set by the backend):
#   CDB_NAME CDB_CUSTOMER CDB_LOCATION(this|another) CDB_HOST CDB_PORT CDB_USER
#   CDB_OWNER (customer|runshore; PMM environment label customer|demo)
#   CDB_SECRET_FILE   file with CUSTOMER_DB_PASS_B64=<base64 password> (mode 600)
# Output protocol (read by the backend):
#   CHECK PASS|WARN|FAIL <text>
#   ADDRESS <host:port>
#   RESULT=OK|FAIL
#   DISCOVER_JSON {...}        (discover only: server, schemas, largest tables, tables without a primary key)
#   DISCOVER_ACCOUNTS [...]|null   (discover only: user@host list, never password hashes)
#   ACTIVITY_JSON {...}        (activity only: top statements, two status readings, waits, replication)
#   MONITOR_JSON {...}         (monitor only: PMM registration, collector agents, mysql_up and last sample time)
# Runs on the host where RunShore runs (Linux, Lima VM, Windows WSL); uses kubectl and the
# PMM server pod. The password is never printed.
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

for v in CDB_NAME CDB_CUSTOMER CDB_LOCATION CDB_PORT CDB_USER CDB_SECRET_FILE; do
  [ -n "${!v:-}" ] || { fail "missing input $v"; finish; }
done
[[ "$CDB_NAME" =~ ^[a-z0-9][a-z0-9-]{1,40}$ ]] || { fail "invalid name"; finish; }
[[ "$CDB_PORT" =~ ^[0-9]{1,5}$ ]] || { fail "invalid port"; finish; }
SVC="$CDB_NAME"
# PMM's environment label follows the owner: RunShore's own demo databases are "demo", the customer's "customer",
# so DEMO and LIVE stay apart in PMM's dashboards and Query Analytics.
case "${CDB_OWNER:-customer}" in runshore) PMM_ENV=demo;; *) PMM_ENV=customer;; esac
LABEL_CUSTOMER="$(printf '%s' "$CDB_CUSTOMER" | tr -c 'A-Za-z0-9_-' '_' | cut -c1-60)"

# PMM settings: read values only (sourcing pmm.env would switch on "set -e").
envval() { sed -nE "s/^(export[[:space:]]+)?$1=\"?([^\"]*)\"?.*/\2/p" "$R/shared/env/pmm.env" 2>/dev/null | head -1; }
NS="$(envval PMM_NAMESPACE)"; NS="${NS:-pmm}"
PMM_ADMIN_USER="$(envval PMM_ADMIN_USER)"; PMM_ADMIN_USER="${PMM_ADMIN_USER:-admin}"

show "kubectl get pods -n $NS -l app.kubernetes.io/component=pmm-server"
POD="$(kubectl get pods -n "$NS" -l app.kubernetes.io/component=pmm-server --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"
if [ -z "$POD" ]; then
  fail "PMM is not running here. Deploy PMM in BUILD mode (Observability > PMM) first."
  finish
fi
pass "PMM server pod $POD is running (namespace $NS)"
# The PMM pod has more than one container. Name it on every kubectl exec: without -c, kubectl adds a
# "Defaulted container" notice to the output, and this script would read that notice as the answer.
PMM_CTR="$(kubectl get pod "$POD" -n "$NS" -o jsonpath='{.spec.containers[0].name}' 2>/dev/null)"; PMM_CTR="${PMM_CTR:-pmm}"

pmm_auth() {  # authenticate the server pod's bundled agent for add/remove (same rule as RunShore's own registration)
  local raw enc c o i
  raw="$(kubectl get secret pmm-secret -n "$NS" -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' 2>/dev/null | base64 --decode 2>/dev/null)"
  enc=""; for (( i=0; i<${#raw}; i++ )); do c="${raw:$i:1}"; case "$c" in [-_.~a-zA-Z0-9]) o="$c";; *) printf -v o '%%%02X' "'$c";; esac; enc+="$o"; done
  PMM_URL="https://${PMM_ADMIN_USER}:${enc}@127.0.0.1:8443"
  # Never --force: it removes the node pmm-0 with ALL its services and agents (Platform Operations ones included).
  # "already exists" is the normal state after the first run (same rule as kubernetes/mysql/register.sh).
  local out
  if out="$(kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin config --server-url="$PMM_URL" --server-insecure-tls 2>&1)"; then
    :
  elif printf '%s' "$out" | grep -q 'already exists'; then
    :
  else
    echo "  note: pmm-admin config: $(printf '%s\n' "$out" | sed -E 's#//[^@/]*@#//***@#g' | tail -1)"
  fi
}
in_pmm() { kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin list 2>/dev/null | awk '{print $2}' | grep -qx "$SVC"; }

if [ "$ACTION" = unregister ]; then
  pmm_auth
  show "pmm-admin remove mysql $SVC"
  kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin remove mysql --server-url="$PMM_URL" --server-insecure-tls "$SVC" >/dev/null 2>&1 || true
  if in_pmm; then fail "$SVC is still registered in PMM"; else pass "$SVC is no longer registered in PMM"; fi
  finish
fi

# ---- monitor: what PMM knows about this customer database (asks PMM only, not the database) ----
if [ "$ACTION" = monitor ]; then
  # Read-only: no pmm-admin config here. pmm-admin list works over the pod's local trust.
  show "pmm-admin list   (services and their collector agents)"
  L="$(kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin list 2>/dev/null)"
  SID="$(printf '%s\n' "$L" | awk -v s="$SVC" '$2 == s {print $NF; exit}')"
  if [ -z "$SID" ]; then
    fail "$SVC is not registered in PMM. Register it under Connect."
    echo 'MONITOR_JSON {"registered":false,"agents":[],"up":null,"last_sample":null}'
    finish
  fi
  pass "$SVC is registered in PMM (service $SID)"
  AGENTS=""; ALL_RUNNING=1
  while read -r atype astatus; do
    [ -n "$atype" ] || continue
    AGENTS="${AGENTS:+$AGENTS,}{\"type\":\"$atype\",\"status\":\"$astatus\"}"
    if [ "$astatus" = Running ]; then pass "PMM collector $atype is running"; else warn "PMM collector $atype is $astatus"; ALL_RUNNING=0; fi
  done < <(printf '%s\n' "$L" | awk -v id="$SID" 'index($0, id) && $1 != "MySQL" {print $1, $2}' | tr -cd 'A-Za-z0-9_ \n-')
  [ -n "$AGENTS" ] || { warn "No collector agents listed for $SVC"; ALL_RUNNING=0; }
  show "PMM metrics: mysql_up{service_name=\"$SVC\"} and timestamp(mysql_up{...})   (is it up; when PMM really collected it, by PMM's own clock)"
  RAWPW="$(kubectl get secret pmm-secret -n "$NS" -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' 2>/dev/null | base64 --decode 2>/dev/null)"
  promq() { kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- curl -sk --max-time 10 -u "$PMM_ADMIN_USER:$RAWPW" -G "https://127.0.0.1:8443/prometheus/api/v1/query" --data-urlencode "query=$1" 2>/dev/null | grep -oE '"value":\[[0-9.]+,"[0-9.]+"\]' | head -1; }
  V="$(promq "mysql_up{service_name=\"$SVC\"}")"
  T="$(promq "timestamp(mysql_up{service_name=\"$SVC\"})")"
  unset RAWPW
  UP=null; LAST=null; AGE=null; CHECKED=null
  if [ -n "$V" ]; then
    UP="$(printf '%s' "$V" | sed -E 's/.*,"([0-9]+)(\.[0-9]+)?"\]/\1/')"
    if [ "$UP" = 1 ]; then pass "Database is up according to PMM (mysql_up = 1)"; else fail "PMM reports the database as down (mysql_up = $UP)"; fi
  else
    warn "PMM has no recent mysql_up sample for $SVC yet (metrics can take a minute after registering)"
  fi
  if [ -n "$T" ]; then
    CHECKED="$(printf '%s' "$T" | sed -E 's/.*\[([0-9]+)(\.[0-9]+)?,.*/\1/')"
    LAST="$(printf '%s' "$T" | sed -E 's/.*,"([0-9]+)(\.[0-9]+)?"\]/\1/')"
    AGE=$(( CHECKED - LAST ))
    if [ "$AGE" -le 120 ]; then pass "PMM last collected from it ${AGE} s before this check (PMM's clock)"; else warn "PMM's last sample is ${AGE} s old: collection may have stopped"; fi
  fi
  printf 'MONITOR_JSON {"registered":true,"service_id":"%s","agents":[%s],"all_running":%s,"up":%s,"last_sample":%s,"sample_age_s":%s,"checked_at":%s}\n' \
    "$(printf '%s' "$SID" | tr -cd 'A-Za-z0-9/_-')" "$AGENTS" "$( [ "$ALL_RUNNING" = 1 ] && echo true || echo false)" "$UP" "$LAST" "$AGE" "$CHECKED"
  finish
fi

# ---- address --------------------------------------------------------------------------
if [ "$CDB_LOCATION" = this ]; then
  # From inside a pod, 127.0.0.1 is the pod itself. The node's address reaches this machine.
  show "kubectl get nodes (InternalIP of this machine)"
  HOST="$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}' 2>/dev/null)"
  [ -n "$HOST" ] || { fail "cannot work out this machine's address from Kubernetes"; finish; }
  pass "This machine is $HOST as seen from RunShore's cluster"
else
  HOST="${CDB_HOST:-}"
  [[ "$HOST" =~ ^[A-Za-z0-9.:-]{1,253}$ ]] || { fail "invalid host"; finish; }
fi
echo "ADDRESS $HOST:$CDB_PORT"

# ---- password -------------------------------------------------------------------------
if [ ! -e "$CDB_SECRET_FILE" ]; then
  fail "the stored password file is missing ($(basename "$(dirname "$CDB_SECRET_FILE")")/$(basename "$CDB_SECRET_FILE")). Use Edit to enter the password again."; finish
elif [ ! -r "$CDB_SECRET_FILE" ]; then
  fail "the stored password file exists but user $(id -un) cannot read it (owner: $(stat -c %U "$CDB_SECRET_FILE" 2>/dev/null || stat -f %Su "$CDB_SECRET_FILE")). Use Edit to enter the password again."; finish
fi
# runshore-observe-sqlwhere-v1: GNU base64 (Linux, WSL) and macOS base64 both take --decode; older macOS only -D.
ENC="$(sed -n 's/^CUSTOMER_DB_PASS_B64=//p' "$CDB_SECRET_FILE" | head -1 | tr -d '\r\n ')"
PASS="$(printf '%s' "$ENC" | base64 --decode 2>/dev/null || printf '%s' "$ENC" | base64 -D 2>/dev/null)"; unset ENC
[ -n "$PASS" ] || { fail "the stored password cannot be read. Remove and add the database again."; finish; }

# ---- 1. network, from inside the cluster -----------------------------------------------
show "kubectl exec $POD -c $PMM_CTR -- bash -c '</dev/tcp/$HOST/$CDB_PORT'   (TCP from inside RunShore's cluster)"
if kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- bash -c "timeout 5 bash -c '</dev/tcp/$HOST/$CDB_PORT'" >/dev/null 2>&1; then
  pass "Network: RunShore's cluster reaches $HOST:$CDB_PORT"
else
  fail "Network: RunShore's cluster cannot reach $HOST:$CDB_PORT (database not listening on that address, or a firewall/port forward is missing)"
  finish
fi

# ---- 2. login and read-only check --------------------------------------------------------
# A mysql client inside the PMM pod is preferred (same network path as PMM); otherwise this host's client.
# runshore-observe-sqlwhere-v1: the login check runs where a mysql client is, in this order:
#   1. the PMM server pod  2. the PMM client pod (same cluster, same network path as PMM)  3. this host.
# The network check is then repeated from that same place, so both checks use one path.
SQL_WHERE=""; CPOD=""; CCTR=""
if kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- sh -c 'command -v mysql' >/dev/null 2>&1; then SQL_WHERE=pod
else
  CPOD="$(kubectl get pods -n "$NS" --field-selector=status.phase=Running -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null | grep -m1 '^pmm-client-' || true)"
  if [ -n "$CPOD" ]; then
    CCTR="$(kubectl get pod "$CPOD" -n "$NS" -o jsonpath='{.spec.containers[0].name}' 2>/dev/null)"
    if kubectl exec -n "$NS" "$CPOD" -c "$CCTR" -- sh -c 'command -v mysql' >/dev/null 2>&1; then SQL_WHERE=clientpod; fi
  fi
  if [ -z "$SQL_WHERE" ] && command -v mysql >/dev/null 2>&1; then SQL_WHERE=host; fi
fi
# SQL_HOST is the address this host's client uses. A Kubernetes service name (<svc>.<namespace>.svc[.cluster.local],
# e.g. RunShore's own demo database) only resolves inside the cluster; the host uses the service's cluster IP,
# which the node reaches. PMM still registers HOST, because PMM runs inside the cluster.
SQL_HOST="$HOST"
if [ "$SQL_WHERE" = host ] && [[ "$HOST" =~ ^([a-z0-9-]+)\.([a-z0-9-]+)\.svc(\.cluster\.local)?$ ]]; then
  show "kubectl get svc ${BASH_REMATCH[1]} -n ${BASH_REMATCH[2]} -o jsonpath={.spec.clusterIP}   (cluster name -> cluster IP for this host's client)"
  CIP="$(kubectl get svc "${BASH_REMATCH[1]}" -n "${BASH_REMATCH[2]}" -o jsonpath='{.spec.clusterIP}' 2>/dev/null)"
  if [[ "$CIP" =~ ^[0-9.]+$ ]]; then SQL_HOST="$CIP"; else warn "could not find the cluster IP of $HOST; trying the name"; fi
fi
case "$SQL_WHERE" in
  pod) pass "Login check runs in the PMM server pod $POD (same place as the network check)";;
  clientpod)
    pass "Login check runs in the PMM client pod $CPOD (no mysql client in $POD)"
    if kubectl exec -n "$NS" "$CPOD" -c "$CCTR" -- sh -c 'command -v bash && command -v timeout' >/dev/null 2>&1; then
      show "kubectl exec $CPOD -c $CCTR -- bash -c '</dev/tcp/$HOST/$CDB_PORT'   (network check from the same place as the login check)"
      if kubectl exec -n "$NS" "$CPOD" -c "$CCTR" -- bash -c "timeout 5 bash -c '</dev/tcp/$HOST/$CDB_PORT'" >/dev/null 2>&1; then
        pass "Network: the PMM client pod reaches $HOST:$CDB_PORT"
      else
        fail "Network: the PMM client pod $CPOD cannot reach $HOST:$CDB_PORT"; finish
      fi
    else
      warn "Network re-check from $CPOD skipped (no bash/timeout in that pod); the login check below still shows whether it connects"
    fi;;
  host)
    pass "Login check runs on this host ($(uname -s)): there is no mysql client in the PMM pods"
    if command -v nc >/dev/null 2>&1; then
      show "nc -z -w 5 $SQL_HOST $CDB_PORT   (network check from the same place as the login check)"
      if nc -z -w 5 "$SQL_HOST" "$CDB_PORT" >/dev/null 2>&1; then pass "Network: this host reaches $SQL_HOST:$CDB_PORT"
      else fail "Network: this host cannot reach $SQL_HOST:$CDB_PORT"; finish; fi
    fi;;
esac
q() {  # q "<sql>"  -> one value per line, no headers
  if [ "$SQL_WHERE" = pod ] || [ "$SQL_WHERE" = clientpod ]; then
    local p="$POD" c="$PMM_CTR"
    if [ "$SQL_WHERE" = clientpod ]; then p="$CPOD"; c="$CCTR"; fi
    # The password goes in on stdin, never on the command line (not in kubectl's or the pod's process list).
    printf '%s\n' "$PASS" | kubectl exec -i -n "$NS" "$p" -c "$c" -- sh -c 'IFS= read -r MYSQL_PWD; export MYSQL_PWD; exec mysql "$@"' sh \
      -h "$HOST" -P "$CDB_PORT" -u "$CDB_USER" --connect-timeout=5 -N -B -r -e "$1"
  else
    MYSQL_PWD="$PASS" mysql -h "$SQL_HOST" -P "$CDB_PORT" -u "$CDB_USER" --connect-timeout=5 -N -B -r -e "$1"
  fi
}
if [ -z "$SQL_WHERE" ]; then
  warn "Login and read-only checks skipped: no mysql client here (install mysql-client). PMM still checks the login when registering."
else
  show "mysql -h $SQL_HOST -P $CDB_PORT -u $CDB_USER -e 'SELECT VERSION()'   (from the $SQL_WHERE; password not shown)"
  if V="$(q 'SELECT VERSION()' 2>&1)"; then
    pass "Login: $CDB_USER accepted (MySQL $V)"
  else
    fail "Login: $CDB_USER was refused ($(printf '%s' "$V" | tail -1 | sed 's/^ERROR [0-9]* ([0-9A-Z]*): //'))"
    if printf '%s' "$V" | grep -q 'Access denied'; then
      warn "MySQL has no account '$CDB_USER' for the address it saw (shown after @ above), or the password differs. On the database: SELECT user, host, plugin, account_locked, password_expired FROM mysql.user WHERE user='$CDB_USER';  Through a Windows port proxy every connection arrives from the Windows host itself."
    fi
    finish
  fi
  show "SHOW GRANTS FOR CURRENT_USER()"
  G="$(q 'SHOW GRANTS FOR CURRENT_USER()' 2>/dev/null)"
  # privileges are the part between GRANT and ON
  PRIVS="$(printf '%s\n' "$G" | sed -nE 's/^GRANT (.*) ON .*/\1/p' | tr ',' '\n' | sed 's/^ *//; s/ *$//' | tr 'a-z' 'A-Z' | sort -u)"
  BAD="$(printf '%s\n' "$PRIVS" | grep -xE 'ALL|ALL PRIVILEGES|INSERT|UPDATE|DELETE|CREATE|DROP|ALTER|INDEX|REFERENCES|TRIGGER|EVENT|EXECUTE|CREATE ROUTINE|ALTER ROUTINE|CREATE VIEW|CREATE TEMPORARY TABLES|LOCK TABLES|FILE|SUPER|SHUTDOWN|CREATE USER|CREATE TABLESPACE|GRANT OPTION|SYSTEM_USER|CONNECTION_ADMIN' | tr '\n' ',' | sed 's/,$//')"
  if printf '%s\n' "$G" | grep -qi 'WITH GRANT OPTION'; then BAD="${BAD:+$BAD,}GRANT OPTION"; fi
  if [ -n "$BAD" ]; then
    fail "Rights: $CDB_USER has data-changing or admin rights ($BAD). Use an account with SELECT, PROCESS, REPLICATION CLIENT (and RELOAD) only."
  else
    pass "Rights: $CDB_USER cannot change data ($(printf '%s\n' "$PRIVS" | grep -v '^USAGE$' | tr '\n' ',' | sed 's/,$//'))"
    # Honest wording: RELOAD (FLUSH commands) is needed by PMM; it cannot change data but is not strictly read-only.
    if printf '%s\n' "$PRIVS" | grep -qx 'RELOAD'; then
      pass "Rights note: RELOAD allows FLUSH commands (PMM uses it). It cannot read or change table data, but it is not strictly read-only."
    fi
  fi
  PS="$(q 'SELECT @@performance_schema' 2>/dev/null)"
  if [ "$PS" = 1 ]; then pass "performance_schema is on: Activity and Query Analytics will have data"
  else warn "performance_schema is off: Activity and Query Analytics stay empty until it is on (needs a MySQL restart)"; fi
fi

# ---- discover: read-only inventory from the system catalogues -----------------------------
if [ "$ACTION" = discover ] && [ "$FAILS" -eq 0 ]; then
  [ -n "$SQL_WHERE" ] || { fail "Discover needs a mysql client here (install mysql-client)."; finish; }
  USER_SCHEMAS="table_schema NOT IN ('mysql','sys','performance_schema','information_schema')"
  read -r -d '' DSQL <<SQL_EOF
SELECT JSON_OBJECT(
 'collected_at', DATE_FORMAT(UTC_TIMESTAMP(), '%Y-%m-%dT%H:%i:%sZ'),
 'collected_as', CURRENT_USER(),
 'server', JSON_OBJECT(
   'version', VERSION(), 'hostname', @@hostname,
   'uptime_s', (SELECT VARIABLE_VALUE+0 FROM performance_schema.global_status WHERE VARIABLE_NAME='Uptime'),
   'threads_connected', (SELECT VARIABLE_VALUE+0 FROM performance_schema.global_status WHERE VARIABLE_NAME='Threads_connected'),
   'settings', JSON_OBJECT(
     'innodb_buffer_pool_size_mb', ROUND(@@innodb_buffer_pool_size/1048576), 'max_connections', @@max_connections,
     'character_set_server', @@character_set_server, 'collation_server', @@collation_server,
     'performance_schema', @@performance_schema, 'slow_query_log', @@slow_query_log, 'long_query_time', @@long_query_time,
     'log_bin', @@log_bin, 'binlog_format', @@binlog_format, 'innodb_flush_log_at_trx_commit', @@innodb_flush_log_at_trx_commit,
     'sql_mode', @@sql_mode, 'time_zone', @@time_zone,
     'sync_binlog', (SELECT VARIABLE_VALUE FROM performance_schema.global_variables WHERE VARIABLE_NAME='sync_binlog'),
     'binlog_expire_logs_seconds', (SELECT VARIABLE_VALUE FROM performance_schema.global_variables WHERE VARIABLE_NAME='binlog_expire_logs_seconds'),
     'expire_logs_days', (SELECT VARIABLE_VALUE FROM performance_schema.global_variables WHERE VARIABLE_NAME='expire_logs_days'),
     'innodb_redo_log_capacity', (SELECT VARIABLE_VALUE FROM performance_schema.global_variables WHERE VARIABLE_NAME='innodb_redo_log_capacity'),
     'innodb_log_file_size', (SELECT VARIABLE_VALUE FROM performance_schema.global_variables WHERE VARIABLE_NAME='innodb_log_file_size'),
     'innodb_log_files_in_group', (SELECT VARIABLE_VALUE FROM performance_schema.global_variables WHERE VARIABLE_NAME='innodb_log_files_in_group'),
     'require_secure_transport', (SELECT VARIABLE_VALUE FROM performance_schema.global_variables WHERE VARIABLE_NAME='require_secure_transport'),
     'have_ssl', (SELECT VARIABLE_VALUE FROM performance_schema.global_variables WHERE VARIABLE_NAME='have_ssl')),
   'this_connection_tls', (SELECT VARIABLE_VALUE <> '' FROM performance_schema.session_status WHERE VARIABLE_NAME='Ssl_cipher')),
 'schemas', (SELECT COALESCE(JSON_ARRAYAGG(JSON_OBJECT('schema', s, 'tables', n, 'data_mb', d, 'index_mb', i, 'rows_est', r)), JSON_ARRAY())
   FROM (SELECT table_schema s, COUNT(*) n, ROUND(SUM(data_length)/1048576,2) d, ROUND(SUM(index_length)/1048576,2) i, SUM(table_rows) r
         FROM information_schema.tables WHERE table_type='BASE TABLE' AND $USER_SCHEMAS GROUP BY table_schema) x),
 'largest_tables', (SELECT COALESCE(JSON_ARRAYAGG(JSON_OBJECT('schema', s, 'table', n, 'engine', e, 'rows_est', r, 'data_mb', d, 'index_mb', i, 'indexes', idx, 'primary_key', pk)), JSON_ARRAY())
   FROM (SELECT t.table_schema s, t.table_name n, t.engine e, t.table_rows r, ROUND(t.data_length/1048576,2) d, ROUND(t.index_length/1048576,2) i,
           (SELECT COUNT(DISTINCT st.index_name) FROM information_schema.statistics st WHERE st.table_schema=t.table_schema AND st.table_name=t.table_name) idx,
           EXISTS(SELECT 1 FROM information_schema.table_constraints c WHERE c.table_schema=t.table_schema AND c.table_name=t.table_name AND c.constraint_type='PRIMARY KEY') pk
         FROM information_schema.tables t WHERE t.table_type='BASE TABLE' AND t.$USER_SCHEMAS
         ORDER BY t.data_length + t.index_length DESC LIMIT 50) x),
 'tables_without_primary_key', (SELECT COALESCE(JSON_ARRAYAGG(JSON_OBJECT('schema', s, 'table', n, 'rows_est', r)), JSON_ARRAY())
   FROM (SELECT t.table_schema s, t.table_name n, t.table_rows r FROM information_schema.tables t
         WHERE t.table_type='BASE TABLE' AND t.$USER_SCHEMAS
           AND NOT EXISTS(SELECT 1 FROM information_schema.table_constraints c WHERE c.table_schema=t.table_schema AND c.table_name=t.table_name AND c.constraint_type='PRIMARY KEY')
         ORDER BY t.table_rows DESC LIMIT 200) x)
)
SQL_EOF
  show "read-only discovery: server settings, schemas, largest 50 tables, tables without a primary key (information_schema, performance_schema)"
  if DJ="$(q "$DSQL" 2>&1)" && printf '%s' "$DJ" | grep -q '^{'; then
    pass "Discovery read $(printf '%s' "$DJ" | grep -o '"schema": "[^"]*"' | sort -u | wc -l | tr -d ' ') schema(s) and the largest tables"
    echo "DISCOVER_JSON $DJ"
  else
    fail "Discovery query failed: $(printf '%s' "$DJ" | tail -1 | sed 's/^ERROR [0-9]* ([0-9A-Z]*): //')"
  fi
  show "SELECT user, host, locked, super/grant rights, password set yes/no FROM mysql.user   (never password hashes)"
  if AJ="$(q "SELECT COALESCE(JSON_ARRAYAGG(JSON_OBJECT('user', user, 'host', host, 'locked', account_locked, 'super', Super_priv = 'Y', 'grant', Grant_priv = 'Y', 'no_password', authentication_string = '' AND plugin NOT IN ('auth_socket','unix_socket'))), JSON_ARRAY()) FROM mysql.user" 2>/dev/null)" && printf '%s' "$AJ" | grep -q '^\['; then
    pass "Accounts: $(printf '%s' "$AJ" | grep -o '"user":' | wc -l | tr -d ' ') listed (user@host only)"
    echo "DISCOVER_ACCOUNTS $AJ"
  else
    warn "Accounts not listed: $CDB_USER cannot read mysql.user (optional; grant SELECT ON mysql.user to include them)"
    echo "DISCOVER_ACCOUNTS null"
  fi
  finish
fi

# ---- activity: what the customer's own application is doing (read-only) --------------------
# Reads statistics MySQL already keeps in performance_schema. Never resets them (a reset is a write)
# and never runs load. RunShore's and PMM's own monitoring statements are left out.
if [ "$ACTION" = activity ] && [ "$FAILS" -eq 0 ]; then
  [ -n "$SQL_WHERE" ] || { fail "Activity needs a mysql client here (install mysql-client)."; finish; }
  [ "${PS:-}" = 1 ] || { fail "performance_schema is off, so MySQL keeps no statement statistics to read. Ask the customer to switch it on (needs a restart)."; finish; }
  read -r -d '' APPFILTER <<'SQL_EOF'
DIGEST_TEXT IS NOT NULL
 AND (SCHEMA_NAME IS NULL OR SCHEMA_NAME NOT IN ('mysql','sys','performance_schema','information_schema'))
 AND DIGEST_TEXT NOT LIKE '%performance_schema%' AND DIGEST_TEXT NOT LIKE '%information_schema%'
 AND DIGEST_TEXT NOT LIKE 'SHOW %' AND DIGEST_TEXT NOT LIKE 'SET %' AND DIGEST_TEXT NOT LIKE 'SELECT @@%'
 AND DIGEST_TEXT NOT LIKE 'SELECT VERSION%' AND DIGEST_TEXT NOT LIKE 'SELECT CURRENT_USER%' AND DIGEST_TEXT NOT LIKE '%mysql%.%user%'
 AND DIGEST_TEXT NOT LIKE 'SELECT `VERSION`%' AND DIGEST_TEXT NOT LIKE 'SELECT `CURRENT_USER`%' AND DIGEST_TEXT NOT LIKE 'SELECT `JSON_%'
SQL_EOF
  # Administration and maintenance statements (accounts, grants, flushes, backup locks, health checks,
  # replication heartbeat) are kept apart from the application's own statements: shown in their own list,
  # and left out of the application lists the assessment reads.
  ADMINMATCH="(DIGEST_TEXT LIKE 'CREATE %USER%' OR DIGEST_TEXT LIKE 'ALTER %USER%' OR DIGEST_TEXT LIKE 'DROP %USER%' OR DIGEST_TEXT LIKE 'RENAME USER%'
 OR DIGEST_TEXT LIKE 'GRANT %' OR DIGEST_TEXT LIKE 'REVOKE %' OR DIGEST_TEXT LIKE 'FLUSH %' OR DIGEST_TEXT LIKE 'LOCK TABLES FOR BACKUP%'
 OR DIGEST_TEXT LIKE 'LOCK INSTANCE FOR BACKUP%' OR DIGEST_TEXT LIKE 'UNLOCK %' OR DIGEST_TEXT LIKE 'KILL %' OR DIGEST_TEXT = 'SELECT ?'
 OR DIGEST_TEXT LIKE 'SELECT \`UUID\` ( )%' OR DIGEST_TEXT LIKE '%\`heartbeat\` . \`heartbeat\`%')"
  BASEFILTER="$APPFILTER"
  APPFILTER="($BASEFILTER) AND NOT $ADMINMATCH"
  ADMINFILTER="($BASEFILTER) AND $ADMINMATCH"
  top() {  # top <ORDER BY column> [WHERE filter] [limit]
    q "SELECT COALESCE(JSON_ARRAYAGG(JSON_OBJECT('digest', d, 'schema', sc, 'count', c, 'total_s', t, 'avg_ms', a, 'rows_examined', re, 'rows_sent', rs, 'no_index_used', ni, 'first_seen', fs, 'last_seen', ls)), JSON_ARRAY())
       FROM (SELECT LEFT(DIGEST_TEXT, 400) d, SCHEMA_NAME sc, COUNT_STAR c, ROUND(SUM_TIMER_WAIT/1e12, 3) t, ROUND(AVG_TIMER_WAIT/1e9, 3) a,
                    SUM_ROWS_EXAMINED re, SUM_ROWS_SENT rs, SUM_NO_INDEX_USED ni,
                    DATE_FORMAT(FIRST_SEEN, '%Y-%m-%d %H:%i:%s') fs, DATE_FORMAT(LAST_SEEN, '%Y-%m-%d %H:%i:%s') ls
             FROM performance_schema.events_statements_summary_by_digest WHERE ${2:-$APPFILTER} ORDER BY $1 DESC LIMIT ${3:-15}) x"
  }
  # SHOW GLOBAL STATUS (not performance_schema.global_status, which leaves out the Com_* counters in MySQL 8)
  STATUS_SQL="SHOW GLOBAL STATUS WHERE Variable_name IN ('Uptime','Questions','Com_select','Com_insert','Com_update','Com_delete','Com_commit','Com_rollback','Threads_connected','Threads_running','Max_used_connections','Innodb_row_lock_waits','Innodb_row_lock_time','Slow_queries','Bytes_received','Bytes_sent','Aborted_connects','Created_tmp_disk_tables','Created_tmp_tables','Innodb_os_log_written','Innodb_data_fsyncs','Select_full_join','Sort_merge_passes')"
  status_json() {  # name<TAB>number lines -> {"name":"number",...}; anything unexpected is dropped
    q "$STATUS_SQL" 2>/dev/null | awk -F'\t' 'BEGIN{printf "{"; n=0} $1 ~ /^[A-Za-z_]+$/ && $2 ~ /^[0-9.]+$/ {printf "%s\"%s\":\"%s\"", (n++ ? "," : ""), $1, $2} END{printf "}"}'
  }
  show "SHOW GLOBAL STATUS (load counters), reading 1"
  S1="$(status_json)"
  show "sleep 5   (two readings give per-second rates)"
  sleep 5
  show "SHOW GLOBAL STATUS (load counters), reading 2"
  S2="$(status_json)"
  show "events_statements_summary_by_digest: top 15 by total time and top 15 by count (application statements only)"
  TT="$(top SUM_TIMER_WAIT 2>&1)"; TC="$(top COUNT_STAR 2>&1)"
  show "events_statements_summary_by_digest: top 10 administration and maintenance statements (kept apart)"
  TA="$(top SUM_TIMER_WAIT "$ADMINFILTER" 10 2>&1)"; printf '%s' "$TA" | grep -qE '^\[' || TA='[]'
  show "events_waits_summary_global_by_event_name (top 10), data_lock_waits (now)"
  WT="$(q "SELECT COALESCE(JSON_ARRAYAGG(JSON_OBJECT('event', e, 'count', c, 'total_s', t)), JSON_ARRAY()) FROM (SELECT EVENT_NAME e, COUNT_STAR c, ROUND(SUM_TIMER_WAIT/1e12, 3) t FROM performance_schema.events_waits_summary_global_by_event_name WHERE EVENT_NAME <> 'idle' AND COUNT_STAR > 0 ORDER BY SUM_TIMER_WAIT DESC LIMIT 10) x" 2>&1)"
  LW="$(q "SELECT COUNT(*) FROM performance_schema.data_lock_waits" 2>/dev/null)"; [[ "$LW" =~ ^[0-9]+$ ]] || LW=null
  OLDEST="$(q "SELECT COALESCE(DATE_FORMAT(MIN(FIRST_SEEN), '%Y-%m-%d %H:%i:%s'), '') FROM performance_schema.events_statements_summary_by_digest" 2>/dev/null)"
  show "replication: performance_schema.replication_connection_status; SHOW REPLICA STATUS if it is a replica"
  RC="$(q "SELECT COUNT(*) FROM performance_schema.replication_connection_status" 2>/dev/null)"
  REPLICA=false; LAG=null
  if [[ "$RC" =~ ^[0-9]+$ ]] && [ "$RC" -gt 0 ]; then
    REPLICA=true
    L="$(q 'SHOW REPLICA STATUS\G' 2>/dev/null | sed -nE 's/^ *Seconds_Behind_(Source|Master): *([0-9]+).*/\2/p' | head -1)"
    [[ "$L" =~ ^[0-9]+$ ]] && LAG="$L"
  fi
  ok_json() { printf '%s' "$1" | grep -qE '^[[{]'; }
  if [ "$S1" != "{}" ] && ok_json "$S1" && ok_json "$S2" && ok_json "$TT" && ok_json "$TC" && ok_json "$WT"; then
    NQ="$(printf '%s' "$TT" | grep -o '"digest":' | wc -l | tr -d ' ')"
    pass "Activity read: application statements, load over 5 seconds, waits$( [ "$REPLICA" = true ] && echo ', replication')"
    [ "$NQ" -gt 0 ] || warn "No application statements recorded yet (statistics start when MySQL starts; let the application run)"
    warn "Host CPU and memory are not visible over a database connection (needs a PMM client on the customer host, or the cloud provider's metrics)"
    printf 'ACTIVITY_JSON {"collected_at":"%s","interval_s":5,"statistics_since":"%s","status_before":%s,"status_after":%s,"top_by_time":%s,"top_by_count":%s,"admin_statements":%s,"waits":%s,"lock_waits_now":%s,"replica":%s,"replica_lag_s":%s}\n' \
      "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$OLDEST" "$S1" "$S2" "$TT" "$TC" "$TA" "$WT" "$LW" "$REPLICA" "$LAG"
  else
    fail "Activity query failed: $(printf '%s\n%s\n%s' "$S1" "$TT" "$WT" | grep -m1 ERROR | sed 's/^ERROR [0-9]* ([0-9A-Z]*): //')"
  fi
  finish
fi

if [ "$ACTION" = test ] || [ "$FAILS" -gt 0 ]; then
  [ "$ACTION" = register ] && [ "$FAILS" -gt 0 ] && echo "  Not registering: fix the FAIL lines first."
  finish
fi

# ---- register -----------------------------------------------------------------------------
pmm_auth
# Query examples hold real values from the customer's statements: switch them off for customer databases.
QX=""
if kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin add mysql --help 2>&1 | grep -q -- '--disable-queryexamples'; then QX="--disable-queryexamples"; fi
show "pmm-admin remove mysql $SVC   (clean start)"
kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin remove mysql --server-url="$PMM_URL" --server-insecure-tls "$SVC" >/dev/null 2>&1 || true
show "pmm-admin add mysql --service-name=$SVC --host=$HOST --port=$CDB_PORT --username=$CDB_USER --password=<stored> --query-source=perfschema ${QX:+$QX }--environment=$PMM_ENV --custom-labels=customer=$LABEL_CUSTOMER,k8s=false,source=runshore-observe"
OUT="$(kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin add mysql --server-url="$PMM_URL" --server-insecure-tls \
        --service-name="$SVC" --host="$HOST" --port="$CDB_PORT" --username="$CDB_USER" --password="$PASS" \
        --query-source=perfschema ${QX:+"$QX"} --environment="$PMM_ENV" \
        --custom-labels="customer=$LABEL_CUSTOMER,k8s=false,source=runshore-observe" 2>&1)"
printf '%s\n' "$OUT" | grep -vi password | sed 's/^/    /' | head -6
if printf '%s' "$OUT" | grep -qi 'added\|Service ID' && in_pmm; then
  pass "Registered in PMM as $SVC (environment $PMM_ENV, customer=$LABEL_CUSTOMER)"
  if [ -n "$QX" ]; then
    pass "Query examples are off: PMM keeps statement shapes (values replaced by ?), not real values"
  else
    warn "This PMM cannot switch off query examples: Query Analytics may keep real values from statements"
  fi
else
  fail "PMM did not accept $SVC: $(printf '%s\n' "$OUT" | grep -vi password | tail -1)"
fi
finish
RS_EOF_FILE

step "1. Install the fix in $REL"
cd "$REPO"
run git log -1 --oneline || true
cur="$(sha "$F")"
if [ "$cur" = "$NEW_SHA" ]; then
  echo "Already installed."
elif [ "$cur" = "$ORIG_SHA" ]; then
  ask "Install the fixed customer_db.sh?" || { echo "Cancelled. Nothing changed."; exit 0; }
  run mkdir -p "$BACKUP"; run cp -p "$F" "$BACKUP/customer_db.sh"
  APPLIED=1
  run cp "$WORK/customer_db.sh" "$F"
  [ "$(sha "$F")" = "$NEW_SHA" ] || { echo "STOP: the file did not write correctly."; exit 1; }
  run bash -n "$F"
  ( cd "$REPO/ui/backend" && run go vet ./routes/ && run go test -count=1 -run 'Customer|Observe' ./routes/ )
  APPLIED=0
  echo "Installed. Backup: $BACKUP/customer_db.sh"
else
  echo "STOP: customer_db.sh differs from the reviewed version (${cur:0:12}). Nothing changed. Send me this output."; exit 1
fi

step "2. Test $DB through the running Mac backend"
echo "+ curl -X POST $API/$DB/test"
OUT="$(call test || true)"
printf '%s' "$OUT" | show_api
OK=0; printf '%s' "$OUT" | grep -q '"result":"OK"\|"lastResult":"OK"' && OK=1
printf '%s' "$OUT" | python3 -c 'import json,sys
try: d=json.load(sys.stdin)
except Exception: sys.exit(1)
sys.exit(0 if not any(c.get("status")=="FAIL" for c in d.get("checks") or []) and (d.get("checks") or []) else 1)' && OK=1 || true

if [ "$OK" = 1 ]; then
  step "3. Register $DB with PMM"
  if ask "Test passed. Register $DB with PMM now (adds this one service; never --force)?"; then
    echo "+ curl -X POST $API/$DB/register"; call register | show_api || true
    echo "+ curl -X POST $API/$DB/monitor   (what PMM itself reports)"; call monitor | show_api || true
    echo; echo "RESULT: fix installed, $DB authenticated; registration result above. Nothing committed."
  else
    echo "RESULT: fix installed, $DB authenticated. Register later from CUSTOMER > Databases > Manage. Nothing committed."
  fi
  exit 0
fi

step "3. Read the account's state on the laptop (read-only)"
echo "MySQL refused the login. Before anything is changed, its account must be looked at:"
echo "which hosts it allows, its plugin, and whether it is locked or expired."
L="$REPO/local/machines.env"; [ -f "$L" ] && . "$L"
LAPTOP=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04; WUSER="${RS_WIN_USER:-}"
if [ -z "$WUSER" ]; then echo "RS_WIN_USER is not set in local/machines.env: cannot reach the laptop's WSL from here."; echo "RESULT: fix installed; login still refused. Send me this output."; exit 1; fi
if ask "Read runshore_monitor's state on the laptop (ssh $LAPTOP, WSL; asks for your WSL sudo password; changes nothing)?"; then
  REMOTE="$(printf '%s\n' \
    'echo "--- MySQL answering on this machine: port and bind address"' \
    'sudo mysql -N -e "SELECT CONCAT(\"port \",@@port,\"  bind \",@@bind_address)"' \
    'echo "--- accounts named runshore_monitor (user, host, plugin, locked, expired)"' \
    'sudo mysql -t -e "SELECT user, host, plugin, account_locked, password_expired FROM mysql.user WHERE user=\"runshore_monitor\""' \
    'echo "--- end"' | base64 | tr -d '\n')"
  echo "+ ssh -t $LAPTOP wsl.exe -d $DISTRO --user $WUSER --exec /bin/bash -lc \"<read-only script, base64>\""
  ssh -t "$LAPTOP" wsl.exe -d "$DISTRO" --user "$WUSER" --exec /bin/bash -lc "\"echo $REMOTE | base64 -d | bash\"" 2>&1 | tr -d '\r' | tee "$WORK/acct.txt" || true
  echo
  if grep -q "runshore_monitor" "$WORK/acct.txt" 2>/dev/null; then
    if grep -E "runshore_monitor *\| *%" "$WORK/acct.txt" >/dev/null && ! grep -E "\| *Y *\|" "$WORK/acct.txt" >/dev/null; then
      echo "READING: the account allows any host (%) and is not locked or expired."
      echo "  So MySQL refused because the PASSWORD differs from the one RunShore stores."
      echo "  Fix: CUSTOMER > Administration > Edit $DB, enter the account's password, Save, Test connection."
    else
      echo "READING: the account exists but not for every host, or it is locked/expired (see above)."
      echo "  Connections through the Windows port proxy arrive from the Windows host (DESKTOP-T8HCCE6)."
    fi
  else
    echo "READING: no account named runshore_monitor on the MySQL that answered (see the port above)."
    echo "  It must be created there (read-only rights: SELECT, PROCESS, REPLICATION CLIENT, RELOAD)."
  fi
fi
echo
echo "RESULT: fix installed; login still refused (cause shown above). Nothing changed on the laptop. Send me this output."
