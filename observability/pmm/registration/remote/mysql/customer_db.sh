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
. "$R/observability/lib/customer_db_where.sh"   # runshore-cdb-where-v1: shared "where the check runs" (all engines, all tools)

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

# runshore-cdb-pmm-optional-v1: Test, Discover and Activity use no observability tool. PMM, New Relic and Splunk stay
# optional: each is registered from the Observability column. Only register/unregister/monitor look for PMM.
case "$ACTION" in test|discover|activity) NO_PMM=1; POD=""
  pass "$ACTION uses no observability tool (PMM, New Relic and Splunk are optional: Observability column)";; esac
[ -n "${NO_PMM:-}" ] || show "kubectl get pods -n $NS -l app.kubernetes.io/component=pmm-server"
[ -n "${NO_PMM:-}" ] || POD="$(kubectl get pods -n "$NS" -l app.kubernetes.io/component=pmm-server --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"
if [ -z "$POD" ] && [ -z "${NO_PMM:-}" ]; then  # runshore-cdb-no-pmm (runshore-cdb-pmm-optional-v1:notrunning): test/discover/activity do not need PMM
  case "$ACTION" in
    test|discover|activity) NO_PMM=1; warn "PMM is not running: PMM-only checks skipped ($ACTION does not need PMM)";;
    *) fail "PMM is not running here. Deploy PMM in BUILD mode (Observability > PMM) first."; finish;;
  esac
fi
[ -n "${NO_PMM:-}" ] || pass "PMM server pod $POD is running (namespace $NS)"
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
cdb_read_password "$CDB_SECRET_FILE" || finish

# ---- 1. network, from inside the cluster -----------------------------------------------
[ -n "${NO_PMM:-}" ] || show "kubectl exec $POD -c $PMM_CTR -- bash -c '</dev/tcp/$HOST/$CDB_PORT'   (TCP from inside RunShore's cluster)"  # runshore-cdb-pmm-optional-v1:netshow
if [ -n "${NO_PMM:-}" ]; then echo "  network: checked below, from the place that runs the login check"  # runshore-cdb-pmm-optional-v1:netwarn
elif kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- bash -c "timeout 5 bash -c '</dev/tcp/$HOST/$CDB_PORT'" >/dev/null 2>&1; then
  pass "Network: RunShore's cluster reaches $HOST:$CDB_PORT"
else
  fail "Network: RunShore's cluster cannot reach $HOST:$CDB_PORT (database not listening on that address, or a firewall/port forward is missing)"
  finish
fi

# ---- 2. login and read-only check --------------------------------------------------------
# runshore-cdb-where-v1: the login check runs at the first place with a mysql client
# (observability/lib/customer_db_where.sh): the PMM server pod, another pod in the cluster, then this host.
# The network check is then repeated from that same place, so both checks use one path.
cdb_choose_place mysql "$HOST"
SQL_WHERE="$CDB_PLACE"; SQL_HOST="$CDB_ADDR"
if [ -n "$SQL_WHERE" ]; then cdb_net_check "$HOST" "$CDB_PORT" || finish; fi
# runshore-mysql-tls-v1: every connection to a customer database is encrypted (same rule as PostgreSQL).
# Oracle/Percona clients take --ssl-mode=REQUIRED; MariaDB clients only --ssl. Either way the TLS check
# below reads the session's own cipher, so an unencrypted connection is a FAIL whatever the client did.
SSLOPT="--ssl-mode=REQUIRED"
if [ -n "$SQL_WHERE" ]; then
  show "mysql --no-defaults --help | grep -- --ssl-mode   (does this client take --ssl-mode? else --ssl)"
  cdb_run MYSQL_PWD sh -c 'mysql --no-defaults --help 2>/dev/null | grep -q -- "--ssl-mode"' >/dev/null 2>&1 || SSLOPT="--ssl"
fi
q() {  # q "<sql>" -> one value per line, no headers. Password on stdin (cdb_run). Encrypted ($SSLOPT).
  # --no-defaults must come first: a password in ~/.my.cnf would otherwise win over MYSQL_PWD.
  cdb_run MYSQL_PWD mysql --no-defaults "$SSLOPT" -h "$SQL_HOST" -P "$CDB_PORT" -u "$CDB_USER" --connect-timeout=5 -N -B -r -e "$1"
}
if [ -z "$SQL_WHERE" ]; then
  warn "Login and read-only checks skipped: no mysql client here (install mysql-client). PMM still checks the login when registering."
else
  show "mysql $SSLOPT -h $SQL_HOST -P $CDB_PORT -u $CDB_USER -e 'SELECT VERSION()'   (from $CDB_PLACE_TEXT; password not shown)"
  if V="$(q 'SELECT VERSION()' 2>&1)"; then
    pass "Login: $CDB_USER accepted (MySQL $V)"
  elif printf '%s' "$V" | grep -qiE 'SSL|TLS'; then
    fail "TLS: the server did not accept an encrypted connection ($(printf '%s' "$V" | tail -1 | sed 's/^ERROR [0-9]* ([0-9A-Z]*): //')). RunShore requires TLS: switch TLS on in MySQL (have_ssl / tls_version)."
    finish
  else
    fail "Login: $CDB_USER was refused ($(printf '%s' "$V" | tail -1 | sed 's/^ERROR [0-9]* ([0-9A-Z]*): //'))"
    if printf '%s' "$V" | grep -q 'Access denied'; then
      warn "MySQL has no account '$CDB_USER' for the address it saw (shown after @ above), or the password differs. On the database: SELECT user, host, plugin, account_locked, password_expired FROM mysql.user WHERE user='$CDB_USER';  Through a Windows port proxy every connection arrives from the Windows host itself."
      warn "If the customer changed this account's password, enter the new one in RunShore: Actions > Change password (stored in RunShore only; the customer's systems are not changed)." # runshore-cdb-password-v1
    fi
    finish
  fi
  # ---- TLS: confirm this connection is encrypted (the session's own status, not the client's flag) ----
  show "SHOW SESSION STATUS WHERE Variable_name IN ('Ssl_version','Ssl_cipher')"
  TLSR="$(q "SHOW SESSION STATUS WHERE Variable_name IN ('Ssl_version','Ssl_cipher')" 2>/dev/null)"
  TLSV="$(printf '%s\n' "$TLSR" | awk -F'\t' '$1=="Ssl_version"{print $2}')"; TLSC="$(printf '%s\n' "$TLSR" | awk -F'\t' '$1=="Ssl_cipher"{print $2}')"
  if [ -n "$TLSC" ]; then
    pass "TLS: this connection is encrypted (${TLSV:+$TLSV }$TLSC)"
    warn "TLS: the server's certificate is not verified yet (no CA supplied); encryption is on"
  else
    fail "TLS: this connection is not encrypted. RunShore requires TLS."; finish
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
# runshore-qx-v1: pmm-admin prints the flag as "--disable-queryexamples" or "--[no-]disable-queryexamples"
# (version-dependent); accept both. Same rule in every engine's customer_db.sh.
HELP="$(kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin add mysql --help 2>&1)"
show "pmm-admin add mysql --help | grep -i queryexamples   (can this PMM keep real values out?)"
printf '%s\n' "$HELP" | grep -i 'queryexamples' | sed 's/^ */    /' | head -3
printf '%s' "$HELP" | grep -qE -- '--(\[no-\])?disable-queryexamples' && QX="--disable-queryexamples"
# runshore-mysql-tls-v1: PMM's own connection is encrypted too; certificate not verified until a CA is supplied.
TLSF=()
printf '%s' "$HELP" | grep -qE -- '--(\[no-\])?tls([[:space:]=]|$)' && TLSF+=(--tls)
printf '%s' "$HELP" | grep -qE -- '--(\[no-\])?tls-skip-verify' && TLSF+=(--tls-skip-verify)
show "pmm-admin remove mysql $SVC   (clean start)"
kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin remove mysql --server-url="$PMM_URL" --server-insecure-tls "$SVC" >/dev/null 2>&1 || true
show "pmm-admin add mysql --service-name=$SVC --host=$HOST --port=$CDB_PORT --username=$CDB_USER --password=<stored> --query-source=perfschema ${QX:+$QX }${TLSF[*]:+${TLSF[*]} }--environment=$PMM_ENV --custom-labels=customer=$LABEL_CUSTOMER,k8s=false,source=runshore-observe"
OUT="$(kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin add mysql --server-url="$PMM_URL" --server-insecure-tls \
        --service-name="$SVC" --host="$HOST" --port="$CDB_PORT" --username="$CDB_USER" --password="$PASS" \
        --query-source=perfschema ${QX:+"$QX"} ${TLSF[@]+"${TLSF[@]}"} --environment="$PMM_ENV" \
        --custom-labels="customer=$LABEL_CUSTOMER,k8s=false,source=runshore-observe" 2>&1)"
cdb_masked "$OUT" | sed 's/^/    /' | head -12   # runshore-cdb-mask-v1: mask, never drop lines
if printf '%s' "$OUT" | grep -qi 'added\|Service ID' && in_pmm; then
  pass "Registered in PMM as $SVC (environment $PMM_ENV, customer=$LABEL_CUSTOMER)"
  if [ "${#TLSF[@]}" -gt 0 ]; then pass "PMM connects with TLS"; else warn "This PMM has no TLS option for MySQL: PMM's own connection may not be encrypted"; fi
  if [ -n "$QX" ]; then
    pass "Query examples are off: PMM keeps statement shapes (values replaced by ?), not real values"
  else
    warn "This PMM cannot switch off query examples: Query Analytics may keep real values from statements"
  fi
else
  fail "PMM did not accept $SVC: $(cdb_reason "$OUT")"
fi
finish
