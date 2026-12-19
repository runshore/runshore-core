#!/usr/bin/env bash
RS_LOCAL_ENV="$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel 2>/dev/null)/local/machines.env"; [ -f "$RS_LOCAL_ENV" ] && . "$RS_LOCAL_ENV"  # this machine's users, paths, addresses (not committed)
# runshore-customer-db-test.sh
# HOW : bash ~/platform-db-macos-rel_v1/tools/environments/runshore-customer-db-test.sh setup|status|remove
# DOCS: docs/design-decisions/customer-database-integration.md (option 3, stage A)
#
# WHERE TO RUN: on the Mac, in Terminal. Everything happens on the Linux Lima VM
# (runshore-linux) through limactl; the Mac itself is not changed.
#
# WHAT (stage A: a "customer database" OUTSIDE Kubernetes, reached over the network):
#   setup   1. checks PMM runs in the Linux VM's k3s (namespace from shared/env/pmm.env)
#           2. installs MySQL 8.0 directly on the VM (not in k3s), port 3307, listening on the VM address
#           3. creates database 'acme' (sample orders) and a monitoring account 'runshore_monitor'
#              (SELECT, PROCESS, REPLICATION CLIENT, RELOAD). Its password is generated once and kept
#              only in shared/secrets/runtime/customer-acme-mysql.env (mode 600, git-ignored); never printed
#           4. connectivity: login from the VM, and a TCP connection from INSIDE k3s (the PMM pod)
#           5. registers it in PMM as a remote instance (pmm-admin add mysql --host/--port), labels
#              customer=acme, k8s=false
#           6. verifies the registration, runs some queries so Query Analytics has data
#           7. read-only assessment: version, uptime, sizes, largest tables, buffer pool, top statements
#   status  read-only: MySQL, TCP from k3s, PMM registration
#   remove  undoes setup: PMM registration, account, database, config, the env file, and MySQL
#           itself if setup installed it
# Idempotent. Nothing of RunShore's own databases or monitoring is touched.
# Log: logs/environments/customer-db-test-<action>-<time>.log (also to the clipboard)
set -u
ACTION="${1:-}"; case "$ACTION" in setup|status|remove) ;; *) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 2;; esac
MREPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"; TS=$(date +%Y%m%d-%H%M%S)
LOG="$MREPO/logs/environments/customer-db-test-$ACTION-$TS.log"; mkdir -p "$(dirname "$LOG")"
exec > >(tee "$LOG") 2>&1
LIMA_VM=runshore-linux; LREPO="${RS_LINUX_REPO:?set in local/machines.env}"
if [ "$ACTION" != status ]; then
  echo "This will $ACTION the test 'customer database' (MySQL on port 3307) on the Linux VM and its PMM registration."
  printf 'Go ahead? (Type y and Enter. Do not paste other commands while this waits.) '
  read -r GO; [ "$GO" = y ] || { echo "Stopped, nothing changed."; exit 0; }
fi
[ "$(limactl list --format '{{.Status}}' "$LIMA_VM" 2>/dev/null)" = Running ] || { echo "Lima VM $LIMA_VM is not running. Nothing done."; exit 1; }

INNER=$(cat <<'IN_EOF'
set -u
ACTION="$1"; R="$2"
PORT=3307; DB=acme; MUSER=runshore_monitor; SVC=customer-acme-mysql
ENVF="$R/shared/secrets/runtime/customer-acme-mysql.env"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/dbplat/customer-mysql.installed"
CNF=/etc/mysql/mysql.conf.d/zz-runshore-customer.cnf
step() { printf '\n---- %s\n' "$*"; }
ok()   { echo "  [OK]   $*"; }
bad()  { echo "  [FAIL] $*"; FAILS=$((FAILS+1)); }
FAILS=0
IP=$(hostname -I | awk '{print $1}')
echo "  machine: $(hostname)   VM address: $IP   repo: $R"
# read values only: shared/env/pmm.env switches on "set -e" when sourced, which would end this script silently
envval() { sed -nE "s/^(export[[:space:]]+)?$1=\"?([^\"]*)\"?.*/\2/p" "$R/shared/env/pmm.env" 2>/dev/null | head -1; }
NS="$(envval PMM_NAMESPACE)"; NS="${NS:-pmm}"; PMM_ADMIN_USER="$(envval PMM_ADMIN_USER)"; PMM_ADMIN_USER="${PMM_ADMIN_USER:-admin}"
pmm_pod() { kubectl get pods -n "$NS" -l app.kubernetes.io/component=pmm-server --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null; }
pmm_auth() {  # same as RunShore's own registration: authenticate the server pod's bundled agent
  local raw enc c o i
  raw=$(kubectl get secret pmm-secret -n "$NS" -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' | base64 --decode)
  enc=""; for (( i=0; i<${#raw}; i++ )); do c="${raw:$i:1}"; case "$c" in [-_.~a-zA-Z0-9]) o="$c";; *) printf -v o '%%%02X' "'$c";; esac; enc+="$o"; done
  PMM_URL="https://${PMM_ADMIN_USER:-admin}:${enc}@127.0.0.1:8443"
  # Never --force: it removes the node pmm-0 with ALL its services and agents (Platform Operations ones included).
  # "already exists" is the normal state after the first run (same rule as kubernetes/mysql/register.sh).
  local out
  if out="$(kubectl exec -n "$NS" "$POD" -- pmm-admin config --server-url="$PMM_URL" --server-insecure-tls 2>&1)"; then
    :
  elif printf '%s' "$out" | grep -q 'already exists'; then
    :
  else
    echo "  note: pmm-admin config: $(printf '%s\n' "$out" | sed -E 's#//[^@/]*@#//***@#g' | tail -1)"
  fi
}
my_monitor() { MYSQL_PWD="$MPASS" mysql -h "$IP" -P "$PORT" -u "$MUSER" --connect-timeout=5 -N -B "$@"; }
my_table()   { MYSQL_PWD="$MPASS" mysql -h "$IP" -P "$PORT" -u "$MUSER" --connect-timeout=5 -t "$@"; }

if [ "$ACTION" = remove ]; then
  step "1. PMM registration"
  POD=$(pmm_pod)
  if [ -n "$POD" ]; then pmm_auth; echo "  + pmm-admin remove mysql $SVC"
    kubectl exec -n "$NS" "$POD" -- pmm-admin remove mysql --server-url="$PMM_URL" --server-insecure-tls "$SVC" 2>&1 | sed 's/^/    /' | tail -2
  else echo "  PMM not running -- nothing to unregister"; fi
  step "2. database, account, config"
  if systemctl is-active --quiet mysql; then
    echo "  + DROP DATABASE IF EXISTS $DB; DROP USER IF EXISTS '$MUSER'@'%'"
    sudo mysql -e "DROP DATABASE IF EXISTS $DB; DROP USER IF EXISTS '$MUSER'@'%';" && ok "dropped"
  fi
  [ -f "$CNF" ] && { echo "  + sudo rm -f $CNF"; sudo rm -f "$CNF"; }
  [ -f "$ENVF" ] && { echo "  + rm -f shared/secrets/runtime/customer-acme-mysql.env"; rm -f "$ENVF"; }
  step "3. MySQL server"
  if [ -f "$STATE" ]; then
    echo "  + sudo apt-get purge -y mysql-server mysql-server-8.0 mysql-server-core-8.0 (installed by setup)"
    sudo systemctl stop mysql 2>/dev/null; sudo DEBIAN_FRONTEND=noninteractive apt-get purge -y -qq mysql-server mysql-server-8.0 mysql-server-core-8.0 >/dev/null 2>&1
    sudo rm -rf /var/lib/mysql /etc/mysql/mysql.conf.d/zz-runshore-customer.cnf; rm -f "$STATE"
    command -v mysqld >/dev/null && bad "mysqld still present" || ok "MySQL server removed (the mysql client tool stays)"
  else echo "  MySQL server was not installed by setup -- left alone"; fi
  echo; [ $FAILS -eq 0 ] && echo "RESULT=OK" || echo "RESULT=FAIL"; exit 0
fi

step "1. PMM in the Linux VM's k3s"
POD=$(pmm_pod)
if [ -z "$POD" ]; then bad "no running PMM server pod in namespace $NS -- deploy PMM on the Kubernetes scope (Linux UI) first"
  [ "$ACTION" = setup ] && { echo "RESULT=FAIL"; exit 0; }
else ok "PMM pod $POD (namespace $NS)"; fi

if [ "$ACTION" = setup ]; then
  step "2. MySQL 8.0 on the VM itself (outside k3s), port $PORT"
  if ! dpkg -s mysql-server >/dev/null 2>&1; then
    echo "  + sudo apt-get install -y mysql-server"
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq mysql-server >/dev/null 2>&1 && { mkdir -p "$(dirname "$STATE")"; date > "$STATE"; ok "installed"; } || { bad "apt-get install mysql-server failed"; echo "RESULT=FAIL"; exit 0; }
  else ok "mysql-server already installed$( [ -f "$STATE" ] && echo ' (by this test)')"; fi
  WANT=$(printf '[mysqld]\nport = %s\nbind-address = 0.0.0.0\nmysqlx-port = 33070\nperformance_schema = ON\n' "$PORT")
  if [ "$(sudo cat "$CNF" 2>/dev/null)" != "$WANT" ]; then
    echo "  + write $CNF (port $PORT, listen on all addresses, performance_schema on); restart mysql"
    printf '%s\n' "$WANT" | sudo tee "$CNF" >/dev/null; sudo systemctl restart mysql
  fi
  sudo systemctl enable --quiet mysql 2>/dev/null
  systemctl is-active --quiet mysql || { echo "  + sudo systemctl start mysql"; sudo systemctl start mysql; }
  for i in $(seq 1 20); do ss -ltnH "sport = :$PORT" | grep -q . && break; sleep 1; done
  ss -ltnH "sport = :$PORT" | grep -q . && ok "listening on port $PORT" || bad "not listening on $PORT"

  step "3. customer database '$DB' and monitoring account '$MUSER'"
  mkdir -p "$(dirname "$ENVF")"
  if [ ! -s "$ENVF" ]; then
    P=$(head -c 64 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 24)
    umask 077; printf 'CUSTOMER_MYSQL_HOST=%s\nCUSTOMER_MYSQL_PORT=%s\nCUSTOMER_MYSQL_USER=%s\nCUSTOMER_MYSQL_PASS=%s\n' "$IP" "$PORT" "$MUSER" "$P" > "$ENVF"; chmod 600 "$ENVF"
    echo "  + new monitoring password generated -> shared/secrets/runtime/customer-acme-mysql.env (mode 600, not shown)"
  fi
  MPASS=$(sed -n 's/^CUSTOMER_MYSQL_PASS=//p' "$ENVF")
  echo "  + sudo mysql: CREATE DATABASE $DB, table orders (5000 sample rows), CREATE/ALTER USER $MUSER, GRANT ..."
  sudo mysql <<SQL
SET SESSION cte_max_recursion_depth = 10000;
CREATE DATABASE IF NOT EXISTS $DB;
CREATE TABLE IF NOT EXISTS $DB.orders (id INT PRIMARY KEY AUTO_INCREMENT, customer VARCHAR(40), amount DECIMAL(10,2), created_at DATETIME DEFAULT CURRENT_TIMESTAMP, KEY (customer));
INSERT INTO $DB.orders (customer, amount)
  SELECT CONCAT('cust-', n % 200), ROUND(RAND()*500, 2) FROM (WITH RECURSIVE s(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM s WHERE n < 5000) SELECT n FROM s) t
  WHERE (SELECT COUNT(*) FROM $DB.orders) = 0;
CREATE USER IF NOT EXISTS '$MUSER'@'%' IDENTIFIED BY '$MPASS';
ALTER USER '$MUSER'@'%' IDENTIFIED BY '$MPASS';
GRANT SELECT, PROCESS, REPLICATION CLIENT, RELOAD ON *.* TO '$MUSER'@'%';
FLUSH PRIVILEGES;
SQL
  [ $? -eq 0 ] && ok "database, table and account in place" || bad "SQL setup failed"
else
  MPASS=$(sed -n 's/^CUSTOMER_MYSQL_PASS=//p' "$ENVF" 2>/dev/null)
  [ -n "$MPASS" ] || { bad "not set up (no shared/secrets/runtime/customer-acme-mysql.env)"; echo "RESULT=FAIL"; exit 0; }
fi

step "4. connectivity"
echo "  + mysql -h $IP -P $PORT -u $MUSER (from the VM, password from the env file)"
V=$(my_monitor -e "SELECT CONCAT(VERSION(), ' on ', @@hostname)" 2>&1) && ok "login from the VM: MySQL $V" || bad "login from the VM failed: $(echo "$V" | tail -1)"
if [ -n "$POD" ]; then
  echo "  + kubectl exec $POD -- bash -c '</dev/tcp/$IP/$PORT'   (TCP from inside k3s)"
  kubectl exec -n "$NS" "$POD" -- bash -c "timeout 5 bash -c '</dev/tcp/$IP/$PORT'" 2>/dev/null && ok "k3s (PMM pod) reaches $IP:$PORT" || bad "k3s cannot reach $IP:$PORT (firewall / network)"
fi

if [ "$ACTION" = setup ] && [ $FAILS -gt 0 ]; then
  echo; echo "  Connectivity is not right yet -- NOT registering in PMM. Fix the [FAIL] lines above and run setup again."
  echo "RESULT=FAIL ($FAILS)"; exit 0
fi
if [ "$ACTION" = setup ] && [ -n "$POD" ]; then
  step "5. register in PMM as a remote instance"
  pmm_auth
  echo "  + pmm-admin remove mysql $SVC   (clean start)"
  kubectl exec -n "$NS" "$POD" -- pmm-admin remove mysql --server-url="$PMM_URL" --server-insecure-tls "$SVC" >/dev/null 2>&1 || true
  echo "  + pmm-admin add mysql --service-name=$SVC --host=$IP --port=$PORT --username=$MUSER --password=<from env file> --query-source=perfschema --environment=customer --custom-labels=customer=acme,k8s=false"
  A=$(kubectl exec -n "$NS" "$POD" -- pmm-admin add mysql --server-url="$PMM_URL" --server-insecure-tls \
      --service-name="$SVC" --host="$IP" --port="$PORT" --username="$MUSER" --password="$MPASS" \
      --query-source=perfschema --environment=customer --custom-labels="customer=acme,k8s=false,source=runshore-customer-test" 2>&1)
  echo "$A" | grep -v -i password | sed 's/^/    /' | head -6
  echo "$A" | grep -qi 'added\|Service ID' && ok "registered" || bad "registration failed"
  step "6. activity for Query Analytics"
  echo "  + 200 read queries on $DB.orders"
  for i in $(seq 1 200); do echo "SELECT customer, SUM(amount) FROM $DB.orders WHERE customer='cust-$((i % 200))' GROUP BY customer;"; done | MYSQL_PWD="$MPASS" mysql -h "$IP" -P "$PORT" -u "$MUSER" -N -B "$DB" >/dev/null 2>&1 && ok "done"
fi

if [ -n "$POD" ]; then
  step "PMM registration"
  echo "  + pmm-admin list | grep $SVC"
  L=$(kubectl exec -n "$NS" "$POD" -- pmm-admin list 2>/dev/null | grep -i "$SVC\|mysqld_exporter\|mysql_perfschema" )
  echo "$L" | sed 's/^/    /' | head -6
  echo "$L" | grep -q "$SVC" && ok "service $SVC is in PMM" || bad "service $SVC not in PMM"
  echo "$L" | grep -i mysqld_exporter | grep -qi running && ok "mysqld_exporter running" || echo "  [INFO] exporter state: see the lines above"
fi

step "7. read-only assessment (as $MUSER)"
my_table -e "SELECT VERSION() AS version, @@hostname AS host, ROUND(@@innodb_buffer_pool_size/1048576) AS buffer_pool_mb, (SELECT VARIABLE_VALUE FROM performance_schema.global_status WHERE VARIABLE_NAME='Uptime') AS uptime_s" 2>/dev/null | sed 's/^/    /'
my_table -e "SELECT table_schema AS db, ROUND(SUM(data_length+index_length)/1048576,2) AS size_mb, COUNT(*) AS tables_n FROM information_schema.tables WHERE table_schema NOT IN ('mysql','sys','performance_schema','information_schema') GROUP BY table_schema" 2>/dev/null | sed 's/^/    /'
my_table -e "SELECT table_schema AS db, table_name AS tbl, table_rows AS rows_est, ROUND((data_length+index_length)/1048576,2) AS size_mb FROM information_schema.tables WHERE table_schema NOT IN ('mysql','sys','performance_schema','information_schema') ORDER BY data_length+index_length DESC LIMIT 5" 2>/dev/null | sed 's/^/    /'
my_table -e "SELECT LEFT(DIGEST_TEXT,70) AS statement, COUNT_STAR AS calls, ROUND(SUM_TIMER_WAIT/1e12,3) AS total_s FROM performance_schema.events_statements_summary_by_digest WHERE SCHEMA_NAME='$DB' ORDER BY SUM_TIMER_WAIT DESC LIMIT 5" 2>/dev/null | sed 's/^/    /'
echo; [ $FAILS -eq 0 ] && echo "RESULT=OK" || echo "RESULT=FAIL ($FAILS)"
IN_EOF
)
echo "==== Customer database test: $ACTION   (Linux VM $LIMA_VM)"
echo "+ limactl shell --workdir / $LIMA_VM bash -l -s -- $ACTION $LREPO"
OUT=$(printf '%s' "$INNER" | limactl shell --workdir / "$LIMA_VM" bash -l -s -- "$ACTION" "$LREPO" 2>&1); echo "$OUT"
echo; echo "==== SUMMARY"
case "$(printf '%s\n' "$OUT" | sed -n 's/^RESULT=//p' | tail -1)" in
  OK) echo "  PASS: $ACTION completed$( [ "$ACTION" = setup ] && echo ' -- open PMM (Linux UI: OPEN PMM) and look for service customer-acme-mysql, environment customer')";;
  *)  echo "  NOT YET: see the [FAIL] lines above";;
esac
echo "Log: $LOG"; pbcopy < "$LOG" && echo "Log copied to the clipboard."
