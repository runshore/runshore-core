#!/usr/bin/env bash
# observability/pmm/registration/remote/mongodb/customer_db.sh
# Test, register, unregister and check monitoring of a CUSTOMER-OWNED MongoDB with PMM.
# Called by the RunShore backend. Same actions and output protocol as remote/mysql/customer_db.sh
# (the adapter contract). Read-only: it never writes to the customer database.
#
# Usage: customer_db.sh test|register|unregister|discover|activity|monitor
#   discover and activity are not available for MongoDB yet (they say so; nothing is read).
# Input (environment, set by the backend):
#   CDB_NAME CDB_CUSTOMER CDB_LOCATION(this|another) CDB_HOST CDB_PORT CDB_USER
#   CDB_OWNER (customer|runshore; PMM environment label customer|demo)
#   CDB_SECRET_FILE   file with CUSTOMER_DB_PASS_B64=<base64 password> (mode 600)
# Output protocol: CHECK PASS|WARN|FAIL <text>, ADDRESS <host:port>, RESULT=OK|FAIL, MONITOR_JSON {...}
# Security: every connection uses TLS (tls=true; MongoDB drivers never fall back to plain text).
# The password reaches mongosh on stdin only (process.env inside mongosh): never on a command line.
# Monitoring account (Percona's documented least privilege): role pmmMonitor (admin) + read (local) +
#   clusterMonitor (admin) [+ directShardOperations on 8.0+]. No write or admin role is accepted.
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

case "$ACTION" in discover|activity)
  fail "$ACTION is not available for MongoDB yet (MySQL and PostgreSQL only). Monitoring through PMM works."; finish;; esac

for v in CDB_NAME CDB_CUSTOMER CDB_LOCATION CDB_PORT CDB_USER CDB_SECRET_FILE; do
  [ -n "${!v:-}" ] || { fail "missing input $v"; finish; }
done
[[ "$CDB_NAME" =~ ^[a-z0-9][a-z0-9-]{1,40}$ ]] || { fail "invalid name"; finish; }
[[ "$CDB_PORT" =~ ^[0-9]{1,5}$ ]] || { fail "invalid port"; finish; }
[[ "$CDB_USER" =~ ^[A-Za-z0-9_.@-]{1,64}$ ]] || { fail "invalid account name"; finish; }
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
    *) fail "PMM is not running here. Start PMM (Observability > PMM) first."; finish;;
  esac
fi
[ -n "${NO_PMM:-}" ] || pass "PMM server pod $POD is running (namespace $NS)"
PMM_CTR="$(kubectl get pod "$POD" -n "$NS" -o jsonpath='{.spec.containers[0].name}' 2>/dev/null)"; PMM_CTR="${PMM_CTR:-pmm}"

pmm_auth() {  # same rule as the MySQL/PostgreSQL adapters: never --force; "already exists" is the normal state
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
  show "pmm-admin remove mongodb $SVC"
  kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin remove mongodb --server-url="$PMM_URL" --server-insecure-tls "$SVC" >/dev/null 2>&1 || true
  if in_pmm; then fail "$SVC is still registered in PMM"; else pass "$SVC is no longer registered in PMM"; fi
  finish
fi

# ---- monitor: what PMM knows about this database (asks PMM only, not the database) ----
if [ "$ACTION" = monitor ]; then
  show "pmm-admin list   (services and their collector agents)"
  L="$(kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin list 2>/dev/null)"
  SID="$(printf '%s\n' "$L" | awk -v s="$SVC" '$2 == s {print $NF; exit}')"
  if [ -z "$SID" ]; then
    fail "$SVC is not registered in PMM. Register it under Databases."
    echo 'MONITOR_JSON {"registered":false,"agents":[],"up":null,"last_sample":null}'; finish
  fi
  pass "$SVC is registered in PMM (service $SID)"
  AGENTS=""; ALL_RUNNING=1
  while read -r atype astatus; do
    [ -n "$atype" ] || continue
    AGENTS="${AGENTS:+$AGENTS,}{\"type\":\"$atype\",\"status\":\"$astatus\"}"
    if [ "$astatus" = Running ]; then pass "PMM collector $atype is running"; else warn "PMM collector $atype is $astatus"; ALL_RUNNING=0; fi
  done < <(printf '%s\n' "$L" | awk -v id="$SID" 'index($0, id) && $1 != "MongoDB" {print $1, $2}' | tr -cd 'A-Za-z0-9_ \n-')
  [ -n "$AGENTS" ] || { warn "No collector agents listed for $SVC"; ALL_RUNNING=0; }
  show "PMM metrics: mongodb_up{service_name=\"$SVC\"} and its timestamp (PMM's own clock)"
  RAWPW="$(kubectl get secret pmm-secret -n "$NS" -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' 2>/dev/null | base64 --decode 2>/dev/null)"
  promq() { kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- curl -sk --max-time 10 -u "$PMM_ADMIN_USER:$RAWPW" -G "https://127.0.0.1:8443/prometheus/api/v1/query" --data-urlencode "query=$1" 2>/dev/null | grep -oE '"value":\[[0-9.]+,"[0-9.]+"\]' | head -1; }
  V="$(promq "mongodb_up{service_name=\"$SVC\"}")"; T="$(promq "timestamp(mongodb_up{service_name=\"$SVC\"})")"
  unset RAWPW
  UP=null; LAST=null; AGE=null; CHECKED=null
  if [ -n "$V" ]; then
    UP="$(printf '%s' "$V" | sed -E 's/.*,"([0-9]+)(\.[0-9]+)?"\]/\1/')"
    if [ "$UP" = 1 ]; then pass "Database is up according to PMM (mongodb_up = 1)"; else fail "PMM reports the database as down (mongodb_up = $UP)"; fi
  else warn "PMM has no recent mongodb_up sample for $SVC yet (metrics can take a minute after registering)"; fi
  if [ -n "$T" ]; then
    CHECKED="$(printf '%s' "$T" | sed -E 's/.*\[([0-9]+)(\.[0-9]+)?,.*/\1/')"; LAST="$(printf '%s' "$T" | sed -E 's/.*,"([0-9]+)(\.[0-9]+)?"\]/\1/')"
    AGE=$(( CHECKED - LAST ))
    if [ "$AGE" -le 120 ]; then pass "PMM last collected from it ${AGE} s before this check (PMM's clock)"; else warn "PMM's last sample is ${AGE} s old: collection may have stopped"; fi
  fi
  printf 'MONITOR_JSON {"registered":true,"service_id":"%s","agents":[%s],"all_running":%s,"up":%s,"last_sample":%s,"sample_age_s":%s,"checked_at":%s}\n' \
    "$(printf '%s' "$SID" | tr -cd 'A-Za-z0-9/_-')" "$AGENTS" "$( [ "$ALL_RUNNING" = 1 ] && echo true || echo false)" "$UP" "$LAST" "$AGE" "$CHECKED"
  finish
fi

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

# ---- 1. network, from inside the cluster (PMM's collectors run in the server pod) ----------
[ -n "${NO_PMM:-}" ] || show "kubectl exec $POD -c $PMM_CTR -- bash -c '</dev/tcp/$HOST/$CDB_PORT'   (TCP from inside RunShore's cluster)"  # runshore-cdb-pmm-optional-v1:netshow
if [ -n "${NO_PMM:-}" ]; then echo "  network: checked below, from the place that runs the login check"  # runshore-cdb-pmm-optional-v1:netwarn
elif kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- bash -c "timeout 5 bash -c '</dev/tcp/$HOST/$CDB_PORT'" >/dev/null 2>&1; then
  pass "Network: RunShore's cluster reaches $HOST:$CDB_PORT"
else
  fail "Network: RunShore's cluster cannot reach $HOST:$CDB_PORT (database not listening on that address, or a firewall/port forward is missing)"; finish
fi

# ---- 2. login, TLS, rights, profiler: one read-only mongosh session --------------------------
cdb_choose_place mongosh "$HOST"
SQL_HOST="$CDB_ADDR"
if [ -z "$CDB_PLACE" ]; then
  fail "No MongoDB client here (mongosh) and none in the PMM pods: install mongosh."; finish
fi
cdb_net_check "$HOST" "$CDB_PORT" || finish
# The script is on the command line (no secret in it); the password is read from process.env inside mongosh.
read -r -d '' JS <<JS_EOF
const u = encodeURIComponent('${CDB_USER}'), p = encodeURIComponent(process.env.CDB_MONGO_PWD || '');
const uri = 'mongodb://' + u + ':' + p + '@${SQL_HOST}:${CDB_PORT}/?authSource=admin&tls=true&tlsAllowInvalidCertificates=true&directConnection=true&serverSelectionTimeoutMS=8000&appName=runshore';
try {
  const d = connect(uri); const a = d.getSiblingDB('admin');
  const cs = a.runCommand({connectionStatus: 1, showPrivileges: true});
  const roles = ((cs.authInfo || {}).authenticatedUserRoles || []).map(r => r.role + '@' + r.db);
  const acts = new Set(); ((cs.authInfo || {}).authenticatedUserPrivileges || []).forEach(x => (x.actions || []).forEach(y => acts.add(y)));
  let prof = 'unknown', rs = '';
  try { const o = a.runCommand({getCmdLineOpts: 1}); prof = (((o.parsed || {}).operationProfiling || {}).mode) || 'off'; rs = (((o.parsed || {}).replication || {}).replSetName) || ''; } catch (e) { prof = 'unreadable'; }
  print('RS_JSON ' + JSON.stringify({ok: true, version: a.version(), roles: roles, actions: Array.from(acts), profiler: prof, replset: rs}));
} catch (e) { print('RS_JSON ' + JSON.stringify({ok: false, error: String(e.message || e).replace(/\/\/[^@]*@/g, '//***@')})); }
JS_EOF
show "mongosh --nodb --norc --quiet --eval '<connect mongodb://$CDB_USER@$SQL_HOST:$CDB_PORT/?authSource=admin&tls=true ...; connectionStatus; getCmdLineOpts>'   (from $CDB_PLACE_TEXT; password on stdin, not shown)"
OUT="$(cdb_run CDB_MONGO_PWD mongosh --nodb --norc --quiet --eval "$JS" 2>&1)"
RSJ="$(printf '%s\n' "$OUT" | sed -n 's/^RS_JSON //p' | tail -1)"
jget() { printf '%s' "$RSJ" | python3 -c 'import json,sys; d=json.load(sys.stdin); v=d.get(sys.argv[1]); print(",".join(v) if isinstance(v,list) else ("" if v is None else v))' "$1" 2>/dev/null; }
if [ -z "$RSJ" ]; then
  fail "mongosh gave no answer: $(cdb_reason "$OUT")"; finish
elif [ "$(jget ok)" != True ]; then
  E="$(jget error)"
  case "$E" in
    *[Aa]uthentication*) fail "Login: $CDB_USER was refused (wrong password, or the account is not in the admin database)"; warn "If the customer changed this account's password, enter the new one in RunShore: Actions > Change password (stored in RunShore only; the customer's systems are not changed).";; # runshore-cdb-password-v1
    *SSL*|*TLS*|*tls*|*ssl*|*handshake*|*"Server selection timed out"*) fail "TLS: no encrypted connection to $SQL_HOST:$CDB_PORT ($E). RunShore requires TLS: set net.tls.mode requireTLS (or preferTLS) with a certificate in mongod.conf.";;
    *) fail "Login failed: $E";;
  esac
  finish
fi
pass "Login: $CDB_USER accepted (MongoDB $(jget version))"
pass "TLS: connected with tls=true (MongoDB never falls back to an unencrypted connection)"
warn "TLS: the server's certificate is not verified yet (no CA supplied); encryption is on"
ROLES="$(jget roles)"; ACTS=",$(jget actions),"
BAD=""
for r in root readWrite readWriteAnyDatabase dbOwner dbAdmin dbAdminAnyDatabase userAdmin userAdminAnyDatabase clusterAdmin clusterManager hostManager restore __system; do
  case ",$ROLES," in *",$r@"*) BAD="${BAD:+$BAD,}$r";; esac
done
for x in insert update remove dropCollection dropDatabase createCollection createIndex dropIndex createUser grantRole; do
  case "$ACTS" in *",$x,"*) BAD="${BAD:+$BAD,}action $x";; esac
done
if [ -n "$BAD" ]; then
  fail "Rights: $CDB_USER can change data or settings ($BAD). Use Percona's monitoring role: pmmMonitor + read@local + clusterMonitor (+ directShardOperations on 8.0+)."
else
  pass "Rights: $CDB_USER cannot change data (${ROLES:-no roles})"
fi
case "$(jget profiler)" in
  all|slowOp) pass "Profiler is on (mode $(jget profiler)): Query Analytics can have data if PMM can keep real values out (decided at Register)";;
  off) warn "Profiler is off: Query Analytics stays empty (operationProfiling.mode: all or slowOp in mongod.conf, then a restart)";;
  *) warn "Profiler state could not be read (needs clusterMonitor): Query Analytics may stay empty";;
esac
RS_NAME="$(jget replset)"

if [ "$ACTION" = test ] || [ "$FAILS" -gt 0 ]; then
  [ "$ACTION" = register ] && [ "$FAILS" -gt 0 ] && echo "  Not registering: fix the FAIL lines first."
  finish
fi

# ---- register -----------------------------------------------------------------------------
pmm_auth
HELP="$(kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin add mongodb --help 2>&1)"
show "pmm-admin add mongodb --help | grep -iE 'queryexamples|tls'   (options this PMM offers)"
printf '%s\n' "$HELP" | grep -iE -- '--(\[no-\])?(disable-queryexamples|tls)' | sed 's/^ */    /' | head -8
QX=""; printf '%s' "$HELP" | grep -qE -- '--(\[no-\])?disable-queryexamples' && QX="--disable-queryexamples"
TLSF=()
printf '%s' "$HELP" | grep -qE -- '--(\[no-\])?tls([[:space:]=]|$)' && TLSF+=(--tls)
printf '%s' "$HELP" | grep -qE -- '--(\[no-\])?tls-skip-verify' && TLSF+=(--tls-skip-verify)
CL=(); [ -n "$RS_NAME" ] && CL=(--cluster="$RS_NAME")
# runshore-mongodb-noqan-v1: customer databases never keep real values (same rule as MySQL/PostgreSQL).
# If this PMM cannot switch query examples off for MongoDB, register WITHOUT Query Analytics
# (--query-source=none): metrics and dashboards still work; no statement texts or values are stored.
QSRC=profiler; [ -n "$QX" ] || QSRC=none
show "pmm-admin remove mongodb $SVC   (clean start)"
kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin remove mongodb --server-url="$PMM_URL" --server-insecure-tls "$SVC" >/dev/null 2>&1 || true
show "pmm-admin add mongodb $SVC $HOST:$CDB_PORT --username=$CDB_USER --password=<stored> --authentication-database=admin --query-source=$QSRC ${QX:+$QX }${TLSF[*]:+${TLSF[*]} }${CL[*]:+${CL[*]} }--environment=$PMM_ENV --custom-labels=customer=$LABEL_CUSTOMER,engine=mongodb,k8s=false,source=runshore-observe"
OUT="$(kubectl exec -n "$NS" "$POD" -c "$PMM_CTR" -- pmm-admin add mongodb --server-url="$PMM_URL" --server-insecure-tls \
        "$SVC" "$HOST:$CDB_PORT" --username="$CDB_USER" --password="$PASS" --authentication-database=admin \
        --query-source="$QSRC" ${QX:+"$QX"} ${TLSF[@]+"${TLSF[@]}"} ${CL[@]+"${CL[@]}"} --environment="$PMM_ENV" \
        --custom-labels="customer=$LABEL_CUSTOMER,engine=mongodb,k8s=false,source=runshore-observe" 2>&1)"
cdb_masked "$OUT" | sed 's/^/    /' | head -12
if printf '%s' "$OUT" | grep -qi 'added\|Service ID' && in_pmm; then
  pass "Registered in PMM as $SVC (environment $PMM_ENV, customer=$LABEL_CUSTOMER)"
  if [ "${#TLSF[@]}" -gt 0 ]; then pass "PMM connects with TLS"; else warn "This PMM has no TLS option for MongoDB: PMM's own connection may not be encrypted"; fi
  if [ -n "$QX" ]; then pass "Query examples are off: PMM keeps statement shapes, not real values"
  else pass "Query Analytics is off for this customer MongoDB: this PMM cannot hide real values in MongoDB query examples, so none are collected (metrics and dashboards work)"; fi
else
  fail "PMM did not accept $SVC: $(cdb_reason "$OUT")"
fi
finish
