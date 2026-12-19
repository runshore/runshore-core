#!/usr/bin/env bash
# observability/pmm/registration/remote/postgresql/customer_db.sh
# Test, register, unregister, discover, read activity from, and check monitoring of a PostgreSQL database
# that RunShore connects to (a customer's own, or RunShore's demo). Called by the RunShore backend.
# Same actions and output protocol as remote/mysql/customer_db.sh (the adapter contract). Read-only:
# it never writes to the database and never resets its statistics.
#
# Usage: customer_db.sh test|register|unregister|discover|activity|monitor
# Input (environment, set by the backend):
#   CDB_NAME CDB_CUSTOMER CDB_LOCATION(this|another) CDB_HOST CDB_PORT CDB_USER
#   CDB_DATABASE      database to connect to (default postgres)
#   CDB_OWNER         customer|runshore (PMM environment label customer|demo)
#   CDB_SECRET_FILE   file with CUSTOMER_DB_PASS_B64=<base64 password> (mode 600)
# Output protocol (read by the backend): CHECK PASS|WARN|FAIL <text>, ADDRESS <host:port>, RESULT=OK|FAIL,
#   DISCOVER_JSON {...}, DISCOVER_ACCOUNTS [...]|null, ACTIVITY_JSON {...}, MONITOR_JSON {...}
# Security: every connection requires TLS (sslmode=require); a server without TLS fails the TLS check.
# The password reaches psql on stdin only: never on a command line, in output or in a log.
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
DB="${CDB_DATABASE:-postgres}"
[[ "$DB" =~ ^[A-Za-z0-9_][A-Za-z0-9_$-]{0,62}$ ]] || { fail "invalid database name"; finish; }
[[ "$CDB_USER" =~ ^[A-Za-z0-9_][A-Za-z0-9_.$-]{0,62}$ ]] || { fail "invalid account name"; finish; }
SVC="$CDB_NAME"
case "${CDB_OWNER:-customer}" in runshore) PMM_ENV=demo;; *) PMM_ENV=customer;; esac
LABEL_CUSTOMER="$(printf '%s' "$CDB_CUSTOMER" | tr -c 'A-Za-z0-9_-' '_' | cut -c1-60)"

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
    *) fail "PMM is not running here. Deploy PMM from DEMO > Environment (Observability > PMM) first."; finish;;
  esac
fi
[ -n "${NO_PMM:-}" ] || pass "PMM server pod $POD is running (namespace $NS)"
# The PMM pod has more than one container. Name it on every kubectl exec: without -c, kubectl adds a
# "Defaulted container" notice to the output, and this script would read that notice as the answer.
PMM_CTR="$(kubectl get pod "$POD" -n "$NS" -o jsonpath='{.spec.containers[0].name}' 2>/dev/null)"; PMM_CTR="${PMM_CTR:-pmm}"

pmm_auth() {  # same rule as the MySQL adapter: never --force; "already exists" is the normal state
  local raw enc c o i out
  raw="$(kubectl get secret pmm-secret -n "$NS" -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' 2>/dev/null | base64 --decode 2>/dev/null)"
  enc=""; for (( i=0; i<${#raw}; i++ )); do c="${raw:$i:1}"; case "$c" in [-_.~a-zA-Z0-9]) o="$c";; *) printf -v o '%%%02X' "'$c";; esac; enc+="$o"; done
  PMM_URL="https://${PMM_ADMIN_USER}:${enc}@127.0.0.1:8443"
  if out="$(kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin config --server-url="$PMM_URL" --server-insecure-tls 2>&1)"; then :
  elif printf '%s' "$out" | grep -q 'already exists'; then :
  else echo "  note: pmm-admin config: $(printf '%s\n' "$out" | sed -E 's#//[^@/]*@#//***@#g' | tail -1)"; fi
}
in_pmm() { kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin list 2>/dev/null | awk '{print $2}' | grep -qx "$SVC"; }

if [ "$ACTION" = unregister ]; then
  pmm_auth
  show "pmm-admin remove postgresql $SVC"
  kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin remove postgresql --server-url="$PMM_URL" --server-insecure-tls "$SVC" >/dev/null 2>&1 || true
  if in_pmm; then fail "$SVC is still registered in PMM"; else pass "$SVC is no longer registered in PMM"; fi
  finish
fi

# ---- monitor: what PMM knows (asks PMM only, not the database) -------------------------------
if [ "$ACTION" = monitor ]; then
  show "pmm-admin list   (services and their collector agents)"
  L="$(kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin list 2>/dev/null)"
  SID="$(printf '%s\n' "$L" | awk -v s="$SVC" '$2 == s {print $NF; exit}')"
  if [ -z "$SID" ]; then
    fail "$SVC is not registered in PMM. Register it under Databases."
    echo 'MONITOR_JSON {"registered":false,"agents":[],"up":null,"last_sample":null}'
    finish
  fi
  pass "$SVC is registered in PMM (service $SID)"
  AGENTS=""; ALL_RUNNING=1
  while read -r atype astatus; do
    [ -n "$atype" ] || continue
    AGENTS="${AGENTS:+$AGENTS,}{\"type\":\"$atype\",\"status\":\"$astatus\"}"
    if [ "$astatus" = Running ]; then pass "PMM collector $atype is running"; else warn "PMM collector $atype is $astatus"; ALL_RUNNING=0; fi
  done < <(printf '%s\n' "$L" | awk -v id="$SID" 'index($0, id) && $1 != "PostgreSQL" {print $1, $2}' | tr -cd 'A-Za-z0-9_ \n-')
  [ -n "$AGENTS" ] || { warn "No collector agents listed for $SVC"; ALL_RUNNING=0; }
  show "PMM metrics: pg_up{service_name=\"$SVC\"} and timestamp(pg_up{...})   (is it up; when PMM really collected it, by PMM's own clock)"
  RAWPW="$(kubectl get secret pmm-secret -n "$NS" -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' 2>/dev/null | base64 --decode 2>/dev/null)"
  promq() { kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- curl -sk --max-time 10 -u "$PMM_ADMIN_USER:$RAWPW" -G "https://127.0.0.1:8443/prometheus/api/v1/query" --data-urlencode "query=$1" 2>/dev/null | grep -oE '"value":\[[0-9.]+,"[0-9.]+"\]' | head -1; }
  V="$(promq "pg_up{service_name=\"$SVC\"}")"
  T="$(promq "timestamp(pg_up{service_name=\"$SVC\"})")"
  unset RAWPW
  UP=null; LAST=null; AGE=null; CHECKED=null
  if [ -n "$V" ]; then
    UP="$(printf '%s' "$V" | sed -E 's/.*,"([0-9]+)(\.[0-9]+)?"\]/\1/')"
    if [ "$UP" = 1 ]; then pass "Database is up according to PMM (pg_up = 1)"; else fail "PMM reports the database as down (pg_up = $UP)"; fi
  else
    warn "PMM has no recent pg_up sample for $SVC yet (metrics can take a minute after registering)"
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

# ---- address --------------------------------------------------------------------------------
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

# ---- password -------------------------------------------------------------------------
cdb_read_password "$CDB_SECRET_FILE" || finish

# ---- 1. network, from inside the cluster -------------------------------------------------------
[ -n "${NO_PMM:-}" ] || show "kubectl exec $POD -c $PMM_CTR -- bash -c '</dev/tcp/$HOST/$CDB_PORT'   (TCP from inside RunShore's cluster)"  # runshore-cdb-pmm-optional-v1:netshow
if [ -n "${NO_PMM:-}" ]; then echo "  network: checked below, from the place that runs the login check"  # runshore-cdb-pmm-optional-v1:netwarn
elif kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- bash -c "timeout 5 bash -c '</dev/tcp/$HOST/$CDB_PORT'" >/dev/null 2>&1; then
  pass "Network: RunShore's cluster reaches $HOST:$CDB_PORT"
else
  fail "Network: RunShore's cluster cannot reach $HOST:$CDB_PORT (database not listening on that address, or a firewall/port forward is missing)"
  finish
fi

# ---- 2. client ------------------------------------------------------------------------------------
# runshore-cdb-where-v1: psql runs at the first place that has it (observability/lib/customer_db_where.sh):
# the PMM server pod, another pod in the cluster, then this host; the network check is repeated from there.
cdb_choose_place psql "$HOST"
SQL_WHERE="$CDB_PLACE"; SQL_HOST="$CDB_ADDR"
if [ -n "$SQL_WHERE" ]; then cdb_net_check "$HOST" "$CDB_PORT" || finish; fi
# qd <database> "<sql>": one value per line. TLS required (sslmode=require). The password goes in on stdin.
qd() {
  cdb_run PGPASSWORD psql "host=$SQL_HOST port=$CDB_PORT dbname=$1 user=$CDB_USER sslmode=require connect_timeout=5 application_name=runshore" -X -q -At -v ON_ERROR_STOP=1 -c "$2"
}
q() { qd "$DB" "$1"; }
# JSON results on one line (json_agg puts line breaks between elements; the backend reads one line).
# A line break inside a JSON value is always escaped as \n, so removing raw line breaks is safe.
qj() { qd "$@" | tr -d '\n'; }
pgerr() { printf '%s\n' "$1" | grep -v '^$' | tail -1 | sed -E 's/^psql: error: //; s/connection to server at "[^"]*" \([^)]*\), port [0-9]+ failed: //'; }

if [ -z "$SQL_WHERE" ]; then
  fail "No PostgreSQL client here (psql) and none in the PMM pod: install postgresql-client."
  finish
fi
show "psql \"host=$SQL_HOST port=$CDB_PORT dbname=$DB user=$CDB_USER sslmode=require\" -c 'SELECT version()'   (from $CDB_PLACE_TEXT; password on stdin, not shown)"
if V="$(q "SELECT current_setting('server_version')" 2>&1)" && [ -n "$V" ]; then
  pass "Login: $CDB_USER accepted on database $DB (PostgreSQL $V)"
else
  E="$(pgerr "$V")"
  case "$E" in
    *"SSL"*|*"ssl"*|*"no encryption"*) fail "TLS: the server did not accept an encrypted connection ($E). RunShore requires TLS: switch ssl on in PostgreSQL." ;;
    *"password authentication failed"*|*"authentication failed"*) fail "Login: $CDB_USER was refused (wrong password or account)"; warn "If the customer changed this account's password, enter the new one in RunShore: Actions > Change password (stored in RunShore only; the customer's systems are not changed)." ;; # runshore-cdb-password-v1
    *"no pg_hba.conf entry"*) fail "Login: the server's pg_hba.conf does not allow $CDB_USER from RunShore's address ($E)" ;;
    *"does not exist"*) fail "Login: $E" ;;
    *) fail "Login failed: $E" ;;
  esac
  finish
fi
NUM="$(q "SELECT current_setting('server_version_num')" 2>/dev/null)"; [[ "$NUM" =~ ^[0-9]+$ ]] || NUM=0

# ---- 3. TLS: confirm this connection is encrypted ---------------------------------------------
show "SELECT ssl, version, cipher FROM pg_stat_ssl WHERE pid = pg_backend_pid()"
TLS="$(q "SELECT ssl::text || ' ' || coalesce(version,'') || ' ' || coalesce(cipher,'') FROM pg_stat_ssl WHERE pid = pg_backend_pid()" 2>/dev/null)"
case "$TLS" in
  true*) pass "TLS: this connection is encrypted (${TLS#true })"
         warn "TLS: the server's certificate is not verified yet (no CA supplied); encryption is on" ;;
  *) fail "TLS: this connection is not encrypted. RunShore requires TLS."; finish ;;
esac
[ "$NUM" -ge 130000 ] || warn "PostgreSQL $V is older than 13: Activity and some checks are not supported"

# ---- 4. rights: refuse an account that can change data ------------------------------------------
read -r -d '' RSQL <<'SQL_EOF'
SELECT concat_ws(',',
  CASE WHEN r.rolsuper THEN 'superuser' END,
  CASE WHEN r.rolcreaterole THEN 'CREATEROLE' END,
  CASE WHEN r.rolcreatedb THEN 'CREATEDB' END,
  CASE WHEN r.rolbypassrls THEN 'BYPASSRLS' END,
  CASE WHEN EXISTS (SELECT 1 FROM pg_roles w WHERE w.rolname = 'pg_write_all_data') AND pg_has_role(current_user, 'pg_write_all_data', 'MEMBER') THEN 'member of pg_write_all_data' END,
  CASE WHEN (SELECT d.datdba FROM pg_database d WHERE d.datname = current_database()) = r.oid THEN 'owns this database' END,
  CASE WHEN has_database_privilege(current_database(), 'CREATE') THEN 'CREATE on this database' END,
  CASE WHEN EXISTS (SELECT 1 FROM pg_class c WHERE c.relowner = r.oid AND c.relkind IN ('r','p')) THEN 'owns tables' END,
  CASE WHEN EXISTS (SELECT 1 FROM information_schema.role_table_grants g WHERE g.grantee = current_user AND g.privilege_type IN ('INSERT','UPDATE','DELETE','TRUNCATE')) THEN 'INSERT/UPDATE/DELETE/TRUNCATE on tables' END)
  || '|' || CASE WHEN pg_has_role(current_user, 'pg_monitor', 'MEMBER') THEN 'pg_monitor' ELSE '' END
FROM pg_roles r WHERE r.rolname = current_user
SQL_EOF
show "pg_roles, pg_database, pg_class, role_table_grants for $CDB_USER   (can it change data?)"
RR="$(q "$RSQL" 2>&1)"
if [[ "$RR" != *"|"* ]]; then
  fail "Rights could not be read: $(pgerr "$RR")"
else
  BAD="${RR%%|*}"; MON="${RR#*|}"
  if [ -n "$BAD" ]; then
    fail "Rights: $CDB_USER can change data or settings ($BAD). Use a role with LOGIN and pg_monitor only."
  else
    pass "Rights: $CDB_USER cannot change data${MON:+ (member of pg_monitor)}"
  fi
  [ "$MON" = pg_monitor ] || warn "Rights: $CDB_USER is not in pg_monitor: other sessions' statements and settings stay hidden (GRANT pg_monitor TO $CDB_USER)"
fi

# ---- 5. statement statistics: pg_stat_statements --------------------------------------------------
PRELOAD="$(q "SELECT current_setting('shared_preload_libraries')" 2>/dev/null)"
PGSS_DB=""
if [[ "$PRELOAD" == *pg_stat_statements* ]]; then
  TRIED="$DB"; [ "$DB" = postgres ] || TRIED="$DB or postgres"
  for d in "$DB" postgres; do
    if [ "$(qd "$d" "SELECT count(*) FROM pg_extension WHERE extname = 'pg_stat_statements'" 2>/dev/null)" = 1 ]; then PGSS_DB="$d"; break; fi
    [ "$DB" = postgres ] && break
  done
  if [ -n "$PGSS_DB" ]; then pass "pg_stat_statements is on (read from database $PGSS_DB): Activity and Query Analytics will have data"
  else
    # Where is it created, then? Look in the other databases this account may connect to (names only).
    ELSEWHERE=""
    while IFS= read -r other; do
      [ -n "$other" ] || continue
      [ "$(qd "$other" "SELECT count(*) FROM pg_extension WHERE extname = 'pg_stat_statements'" 2>/dev/null)" = 1 ] && ELSEWHERE="${ELSEWHERE:+$ELSEWHERE, }$other"
    done < <(q "SELECT datname FROM pg_database WHERE datallowconn AND NOT datistemplate AND has_database_privilege(datname, 'CONNECT') AND datname NOT IN ('$DB', 'postgres') ORDER BY 1 LIMIT 20" 2>/dev/null)
    if [ -n "$ELSEWHERE" ]; then
      warn "pg_stat_statements is created in database $ELSEWHERE, not in $TRIED: set this connection's Database to $ELSEWHERE (Edit) so Activity and Query Analytics have data"
    else
      warn "pg_stat_statements is loaded but the extension is not created in $TRIED (CREATE EXTENSION pg_stat_statements): Activity stays empty"
    fi
  fi
else
  warn "pg_stat_statements is not loaded (shared_preload_libraries): Activity and Query Analytics stay empty until it is (needs a restart)"
fi

# ---- discover: read-only inventory from the system catalogues ------------------------------------
if [ "$ACTION" = discover ] && [ "$FAILS" -eq 0 ]; then
  read -r -d '' DSQL <<'SQL_EOF'
WITH s AS (SELECT name, setting, unit FROM pg_settings),
t AS (SELECT n.nspname s, c.relname n, c.reltuples::bigint r, pg_relation_size(c.oid) d, pg_indexes_size(c.oid) i,
             (SELECT count(*) FROM pg_index x WHERE x.indrelid = c.oid) idx,
             EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid = c.oid AND k.contype = 'p') pk,
             st.n_dead_tup dead, st.n_live_tup live, to_char(greatest(st.last_autovacuum, st.last_vacuum), 'YYYY-MM-DD HH24:MI:SS') vac
      FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace LEFT JOIN pg_stat_user_tables st ON st.relid = c.oid
      WHERE c.relkind IN ('r','p') AND n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_toast%')
SELECT json_build_object(
 'engine', 'postgresql',
 'collected_at', to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
 'collected_as', current_user,
 'database', current_database(),
 'server', json_build_object(
   'version', current_setting('server_version'), 'hostname', inet_server_addr()::text,
   'uptime_s', extract(epoch FROM now() - pg_postmaster_start_time())::bigint,
   'threads_connected', (SELECT count(*) FROM pg_stat_activity WHERE backend_type = 'client backend'),
   'in_recovery', pg_is_in_recovery(),
   'settings', (SELECT json_object_agg(name, CASE WHEN unit = '8kB' THEN round(setting::numeric * 8 / 1024)::text || ' MB'
                                                     WHEN unit = 'kB' THEN round(setting::numeric / 1024)::text || ' MB'
                                                     WHEN unit IS NOT NULL THEN setting || ' ' || unit ELSE setting END)
                FROM s WHERE name IN ('shared_buffers','max_connections','work_mem','maintenance_work_mem','effective_cache_size',
                  'wal_level','synchronous_commit','fsync','full_page_writes','max_wal_size','archive_mode','track_io_timing',
                  'log_min_duration_statement','ssl','password_encryption','autovacuum','server_encoding','TimeZone',
                  'statement_timeout','idle_in_transaction_session_timeout','shared_preload_libraries','max_replication_slots',
                  'checkpoint_timeout','random_page_cost','huge_pages')),
   'this_connection_tls', (SELECT ssl FROM pg_stat_ssl WHERE pid = pg_backend_pid())),
 'databases', (SELECT coalesce(json_agg(json_build_object('database', datname, 'size_mb', round(pg_database_size(oid) / 1048576.0, 2)) ORDER BY datname), '[]'::json)
               FROM pg_database WHERE NOT datistemplate AND has_database_privilege(datname, 'CONNECT')),
 'schemas', (SELECT coalesce(json_agg(json_build_object('schema', s, 'tables', n, 'data_mb', d, 'index_mb', i, 'rows_est', r)), '[]'::json)
             FROM (SELECT s, count(*) n, round(sum(d) / 1048576.0, 2) d, round(sum(i) / 1048576.0, 2) i, sum(greatest(r, 0)) r FROM t GROUP BY s) x),
 'largest_tables', (SELECT coalesce(json_agg(json_build_object('schema', s, 'table', n, 'engine', 'heap', 'rows_est', greatest(r, 0),
                       'data_mb', round(d / 1048576.0, 2), 'index_mb', round(i / 1048576.0, 2), 'indexes', idx, 'primary_key', pk,
                       'dead_rows', dead, 'live_rows', live, 'last_vacuum', vac)), '[]'::json)
                    FROM (SELECT * FROM t ORDER BY d + i DESC LIMIT 50) x),
 'tables_without_primary_key', (SELECT coalesce(json_agg(json_build_object('schema', s, 'table', n, 'rows_est', greatest(r, 0))), '[]'::json)
                                FROM (SELECT * FROM t WHERE NOT pk ORDER BY r DESC LIMIT 200) x))
SQL_EOF
  show "read-only discovery of database $DB: server settings, databases, schemas, largest 50 tables, tables without a primary key (pg_settings, pg_class, pg_stat_user_tables)"
  if DJ="$(qj "$DB" "$DSQL" 2>&1)" && printf '%s' "$DJ" | grep -q '^{'; then
    pass "Discovery read $(printf '%s' "$DJ" | grep -o '"schema" *: *"[^"]*"' | sort -u | wc -l | tr -d ' ') schema(s) and the largest tables in database $DB"
    echo "DISCOVER_JSON $DJ"
  else
    fail "Discovery query failed: $(pgerr "$DJ")"
  fi
  show "SELECT rolname, can log in, superuser, create role/database FROM pg_roles   (never password hashes)"
  if AJ="$(qj "$DB" "SELECT coalesce(json_agg(json_build_object('user', rolname, 'host', '', 'locked', NOT rolcanlogin, 'super', rolsuper, 'grant', rolcreaterole OR rolcreatedb, 'no_password', null) ORDER BY rolname), '[]'::json) FROM pg_roles WHERE rolname !~ '^pg_'" 2>/dev/null)" && printf '%s' "$AJ" | grep -q '^\['; then
    pass "Roles: $(printf '%s' "$AJ" | grep -o '"user" *:' | wc -l | tr -d ' ') listed (names and flags only)"
    echo "DISCOVER_ACCOUNTS $AJ"
  else
    warn "Roles not listed"; echo "DISCOVER_ACCOUNTS null"
  fi
  finish
fi

# ---- activity: what the application is doing (read-only; statistics never reset) ---------------------
if [ "$ACTION" = activity ] && [ "$FAILS" -eq 0 ]; then
  [ "$NUM" -ge 130000 ] || { fail "Activity needs PostgreSQL 13 or later (this is $V)."; finish; }
  [ -n "$PGSS_DB" ] || { fail "pg_stat_statements is not available, so PostgreSQL keeps no statement statistics to read. Ask for it to be loaded and created."; finish; }
  # RunShore's own statements (this account, which PMM also uses) are left out. Administration and
  # maintenance (roles, grants, vacuum/analyze, checkpoints, health checks, statistics reads by other
  # monitoring) are kept apart from the application's statements, as for MySQL.
  # PostgreSQL regular expressions: \\y is a word boundary (\\b would be a backspace).
  ADMINMATCH="(q.query ~* '^\\s*(CREATE|ALTER|DROP)\\s+(ROLE|USER|DATABASE|EXTENSION|TABLESPACE)\\y' OR q.query ~* '^\\s*ALTER\\s+SYSTEM\\y'
 OR q.query ~* '^\\s*(GRANT|REVOKE|VACUUM|ANALYZE|CHECKPOINT|REINDEX|CLUSTER)\\y'
 OR q.query ~* '^\\s*SELECT\\s+\\\$1\\s*\$' OR q.query ~* '^\\s*SELECT\\s+1\\s*\$' OR q.query ~* '\\mpg_(stat|catalog|settings|database|roles|replication|is_in_recovery|last_)' OR q.query ~* '^\\s*SHOW\\y' OR q.query ~* '^\\s*SET\\y')"
  BASEFILTER="q.userid <> (SELECT oid FROM pg_roles WHERE rolname = current_user) AND q.query NOT IN ('', '<insufficient privilege>')"
  APPFILTER="$BASEFILTER AND NOT $ADMINMATCH"
  ADMINFILTER="$BASEFILTER AND $ADMINMATCH"
  top() {  # top <ORDER BY expression> [WHERE filter] [limit]
    qj "$PGSS_DB" "SELECT coalesce(json_agg(x), '[]'::json) FROM (SELECT left(regexp_replace(regexp_replace(q.query, '''(''''|[^''])*''', '''?''', 'g'), '\\s+', ' ', 'g'), 400) AS digest, d.datname AS schema, q.calls AS count,
        round((q.total_exec_time / 1000)::numeric, 3) AS total_s, round(q.mean_exec_time::numeric, 3) AS avg_ms, NULL::bigint AS rows_examined, q.rows AS rows_sent,
        0 AS no_index_used, q.shared_blks_hit AS blocks_hit, q.shared_blks_read AS blocks_read, q.temp_blks_written AS temp_blocks_written
      FROM pg_stat_statements q LEFT JOIN pg_database d ON d.oid = q.dbid WHERE ${2:-$APPFILTER} ORDER BY $1 DESC LIMIT ${3:-15}) x"
  }
  # One reading of counters (pg_stat_database totals and pg_stat_statements calls by kind), named like
  # the MySQL ones where the meaning is the same, so the screen's rates work for both engines.
  read -r -d '' STATUS_SQL <<'SQL_EOF'
SELECT json_build_object(
 'Uptime', extract(epoch FROM now() - pg_postmaster_start_time())::bigint::text,
 'Questions', (SELECT coalesce(sum(calls), 0)::text FROM pg_stat_statements),
 'Com_select', (SELECT coalesce(sum(calls), 0)::text FROM pg_stat_statements WHERE query ~* '^\s*(WITH\y.*)?SELECT\y'),
 'Com_insert', (SELECT coalesce(sum(calls), 0)::text FROM pg_stat_statements WHERE query ~* '^\s*INSERT\y'),
 'Com_update', (SELECT coalesce(sum(calls), 0)::text FROM pg_stat_statements WHERE query ~* '^\s*UPDATE\y'),
 'Com_delete', (SELECT coalesce(sum(calls), 0)::text FROM pg_stat_statements WHERE query ~* '^\s*DELETE\y'),
 'Com_commit', (SELECT sum(xact_commit)::text FROM pg_stat_database),
 'Com_rollback', (SELECT sum(xact_rollback)::text FROM pg_stat_database),
 'Threads_connected', (SELECT count(*)::text FROM pg_stat_activity WHERE backend_type = 'client backend'),
 'Threads_running', (SELECT count(*)::text FROM pg_stat_activity WHERE backend_type = 'client backend' AND state = 'active'),
 'Max_connections', current_setting('max_connections'),
 'Deadlocks', (SELECT sum(deadlocks)::text FROM pg_stat_database),
 'Temp_files', (SELECT sum(temp_files)::text FROM pg_stat_database),
 'Blks_read', (SELECT sum(blks_read)::text FROM pg_stat_database),
 'Blks_hit', (SELECT sum(blks_hit)::text FROM pg_stat_database))
SQL_EOF
  show "pg_stat_database and pg_stat_statements counters, reading 1"
  S1="$(qj "$PGSS_DB" "$STATUS_SQL" 2>&1)"
  show "sleep 5   (two readings give per-second rates)"
  sleep 5
  show "pg_stat_database and pg_stat_statements counters, reading 2"
  S2="$(qj "$PGSS_DB" "$STATUS_SQL" 2>&1)"
  show "pg_stat_statements: top 15 by total time and top 15 by calls (application statements; RunShore's own left out; every quoted value shown as '?')"
  TT="$(top q.total_exec_time 2>&1)"; TC="$(top q.calls 2>&1)"
  show "pg_stat_statements: top 10 administration and maintenance statements (kept apart)"
  TA="$(top q.total_exec_time "$ADMINFILTER" 10 2>&1)"; printf '%s' "$TA" | grep -qE '^\[' || TA='[]'
  show "pg_stat_activity: what sessions are waiting on now; pg_locks: lock waits now"
  WT="$(qj "$PGSS_DB" "SELECT coalesce(json_agg(json_build_object('event', e, 'count', c, 'total_s', NULL)), '[]'::json) FROM (SELECT wait_event_type || '/' || wait_event e, count(*) c FROM pg_stat_activity WHERE wait_event IS NOT NULL AND backend_type = 'client backend' GROUP BY 1 ORDER BY 2 DESC LIMIT 10) x" 2>&1)"
  LW="$(qd "$PGSS_DB" "SELECT count(*) FROM pg_locks WHERE NOT granted" 2>/dev/null)"; [[ "$LW" =~ ^[0-9]+$ ]] || LW=null
  OLDEST="$(qd "$PGSS_DB" "SELECT to_char(coalesce((SELECT stats_reset FROM pg_stat_statements_info), pg_postmaster_start_time()), 'YYYY-MM-DD HH24:MI:SS')" 2>/dev/null)"
  show "replication: pg_is_in_recovery(), replay lag; pg_stat_replication (standbys of this primary)"
  REPLICA="$(qd "$PGSS_DB" "SELECT pg_is_in_recovery()" 2>/dev/null)"; [ "$REPLICA" = t ] && REPLICA=true || REPLICA=false
  LAG=null
  if [ "$REPLICA" = true ]; then
    L="$(qd "$PGSS_DB" "SELECT coalesce(extract(epoch FROM now() - pg_last_xact_replay_timestamp())::bigint, 0)" 2>/dev/null)"; [[ "$L" =~ ^[0-9]+$ ]] && LAG="$L"
  fi
  STANDBYS="$(qd "$PGSS_DB" "SELECT count(*) FROM pg_stat_replication" 2>/dev/null)"; [[ "$STANDBYS" =~ ^[0-9]+$ ]] || STANDBYS=null
  ok_json() { printf '%s' "$1" | grep -qE '^[[{]'; }
  if ok_json "$S1" && ok_json "$S2" && ok_json "$TT" && ok_json "$TC" && ok_json "$WT"; then
    NQ="$(printf '%s' "$TT" | grep -o '"digest" *:' | wc -l | tr -d ' ')"
    pass "Activity read: application statements, load over 5 seconds, waits now$( [ "$REPLICA" = true ] && echo ', replication')"
    [ "$NQ" -gt 0 ] || warn "No application statements recorded yet (let the application run)"
    warn "Host CPU and memory are not visible over a database connection (needs a PMM client on the host, or the cloud provider's metrics)"
    printf 'ACTIVITY_JSON {"engine":"postgresql","collected_at":"%s","interval_s":5,"statistics_since":"%s","status_before":%s,"status_after":%s,"top_by_time":%s,"top_by_count":%s,"admin_statements":%s,"waits":%s,"waits_are":"now","lock_waits_now":%s,"replica":%s,"replica_lag_s":%s,"standbys":%s}\n' \
      "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$OLDEST" "$S1" "$S2" "$TT" "$TC" "$TA" "$WT" "$LW" "$REPLICA" "$LAG" "$STANDBYS"
  else
    fail "Activity query failed: $(pgerr "$(printf '%s\n%s\n%s' "$S1" "$TT" "$WT" | grep -m1 -i 'error' )")"
  fi
  finish
fi

if [ "$ACTION" = test ] || [ "$FAILS" -gt 0 ]; then
  [ "$ACTION" = register ] && [ "$FAILS" -gt 0 ] && echo "  Not registering: fix the FAIL lines first."
  finish
fi

# ---- register ---------------------------------------------------------------------------------------
[ -n "$PGSS_DB" ] || warn "Registering without pg_stat_statements: PMM shows metrics but no Query Analytics"
pmm_auth
HELP="$(kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin add postgresql --help 2>&1)"
# runshore-qx-v1: "--disable-queryexamples" or "--[no-]disable-queryexamples" (version-dependent); accept both.
show "pmm-admin add postgresql --help | grep -i queryexamples   (can this PMM keep real values out?)"
printf '%s\n' "$HELP" | grep -i 'queryexamples' | sed 's/^ */    /' | head -3
QX=""; printf '%s' "$HELP" | grep -qE -- '--(\[no-\])?disable-queryexamples' && QX="--disable-queryexamples"
# TLS for PMM's own connection too: encrypted; certificate not verified until a CA is supplied.
# runshore-pg-tls-v1: pmm-admin prints the flag as "--tls" or "--[no-]tls" (version-dependent); accept both.
show "pmm-admin add postgresql --help | grep -i tls   (TLS options this PMM offers)"
printf '%s\n' "$HELP" | grep -iE -- '--(\[no-\])?tls' | sed 's/^ */    /' | head -8
TLSF=()
printf '%s' "$HELP" | grep -qE -- '--(\[no-\])?tls([[:space:]=]|$)' && TLSF+=(--tls)
printf '%s' "$HELP" | grep -qE -- '--(\[no-\])?tls-skip-verify' && TLSF+=(--tls-skip-verify)
show "pmm-admin remove postgresql $SVC   (clean start)"
kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin remove postgresql --server-url="$PMM_URL" --server-insecure-tls "$SVC" >/dev/null 2>&1 || true
show "pmm-admin add postgresql --service-name=$SVC --host=$HOST --port=$CDB_PORT --username=$CDB_USER --password=<stored> --database=${PGSS_DB:-$DB} --query-source=pgstatements ${QX:+$QX }${TLSF[*]} --environment=$PMM_ENV --custom-labels=customer=$LABEL_CUSTOMER,engine=postgresql,k8s=false,source=runshore-observe"
OUT="$(kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin add postgresql --server-url="$PMM_URL" --server-insecure-tls \
        --service-name="$SVC" --host="$HOST" --port="$CDB_PORT" --username="$CDB_USER" --password="$PASS" \
        --database="${PGSS_DB:-$DB}" --query-source=pgstatements ${QX:+"$QX"} ${TLSF[@]+"${TLSF[@]}"} --environment="$PMM_ENV" \
        --custom-labels="customer=$LABEL_CUSTOMER,engine=postgresql,k8s=false,source=runshore-observe" 2>&1)"
cdb_masked "$OUT" | sed 's/^/    /' | head -12   # runshore-cdb-mask-v1: mask, never drop lines
if printf '%s' "$OUT" | grep -qi 'added\|Service ID' && in_pmm; then
  pass "Registered in PMM as $SVC (environment $PMM_ENV, customer=$LABEL_CUSTOMER)"
  if [ "${#TLSF[@]}" -gt 0 ]; then pass "PMM connects with TLS"; else warn "This PMM has no TLS option for PostgreSQL: PMM's own connection may not be encrypted"; fi
  if [ -n "$QX" ]; then pass "Query examples are off: PMM keeps statement shapes, not real values"
  else warn "This PMM cannot switch off query examples: Query Analytics may keep real values from statements"; fi
else
  fail "PMM did not accept $SVC: $(cdb_reason "$OUT")"
fi
finish
