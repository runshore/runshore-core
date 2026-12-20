#!/usr/bin/env bash
###############################################################################
# scripts/install/backup_accounts.sh -- customer site: one dedicated, read-only backup account per database
#
# Usage (as root, inside the customer distro or VM; customer_site.sh runs it as stage backup-accounts):
#   bash scripts/install/backup_accounts.sh <linux-user> <repo-path>
# What, per engine installed here (an engine that is not installed is skipped):
#   MySQL 8.4 (port 3307)  runshore_backup@'%', REQUIRE SSL: SELECT, SHOW VIEW, TRIGGER, EVENT, LOCK TABLES on the
#                          WordPress database; PROCESS and SHOW_ROUTINE globally (what mysqldump needs). No writes.
#   PostgreSQL 16          role runshore_backup: LOGIN, pg_read_all_data, CONNECT on django; pg_hba hostssl lines
#                          for database django only; configuration reloaded (no restart).
#   MongoDB 8.0            user runshore_backup in admin with the built-in "backup" role (mongodump only).
# Passwords: generated once, kept in ~<user>/.runshore-customer/<engine>-backup.env (0600, owned by the user),
# never printed, never rotated silently: an account that exists without its file stops the run.
# The customer's copy is the source of truth; RunShore asks for it only when a backup is taken.
# Idempotent: a second run sets the same password and rights again (from the file). No service is restarted.
# Ends with DONE.
###############################################################################
set -Eeuo pipefail
U="${1:?usage: backup_accounts.sh <linux-user> <repo-path>}"; REPO="${2:?usage: backup_accounts.sh <linux-user> <repo-path>}"
trap 'echo "FAIL line $LINENO: $BASH_COMMAND"' ERR
step() { echo; echo "--- $*"; }
fail() { echo "FAIL $*"; exit 1; }
[ "$(id -u)" = 0 ] || fail "run as root"
id "$U" >/dev/null 2>&1 || fail "no Linux user $U here"
UHOME="$(getent passwd "$U" | cut -d: -f6)"; SEC="$UHOME/.runshore-customer"
install -d -m 700 -o "$U" -g "$U" "$SEC"
NAME=runshore_backup
getkv() { [ -f "$1" ] || return 0; sed -n "s/^$2=//p" "$1" | tail -n 1; }
newfile() { # file user-key password-key password-bytes -> writes a new 0600 file, prints nothing
  local f="$1" tmp; tmp="$(mktemp "$SEC/.backup.XXXXXX")"
  ( umask 077; printf '%s=%s\n%s=%s\n' "$2" "$NAME" "$3" "$(openssl rand -hex "$4")" > "$tmp" )
  chown "$U:$U" "$tmp"; chmod 600 "$tmp"; mv -f "$tmp" "$f"
}
active() { systemctl is-active --quiet "$1" 2>/dev/null; }
DONE_ANY=0

step "1. MySQL: $NAME (read-only, TLS required)"
if active mysql; then
  F="$SEC/mysql-backup.env"; WPDB="$(getkv "$SEC/customer-wordpress.env" WP_DB_NAME)"; WPDB="${WPDB:-wordpress}"
  [[ "$WPDB" =~ ^[A-Za-z0-9_]+$ ]] || fail "unexpected WordPress database name in customer-wordpress.env"
  M() { mysql --protocol=socket -N -B "$@"; }
  EXISTS="$(M -e "SELECT COUNT(*) FROM mysql.user WHERE user='$NAME'")"
  PW="$(getkv "$F" MYSQL_BACKUP_PASSWORD)"
  if [ "$EXISTS" != 0 ] && [ -z "$PW" ]; then fail "MySQL account $NAME exists but $F is missing: its password is unknown here. Not rotating it silently."; fi
  if [ -z "$PW" ]; then newfile "$F" MYSQL_BACKUP_USER MYSQL_BACKUP_PASSWORD 24; PW="$(getkv "$F" MYSQL_BACKUP_PASSWORD)"; echo "  [OK] password made and kept in $F (0600)"; else echo "  [OK] password from $F"; fi
  # SQL goes in on stdin: the password is never on a command line
  M <<SQL
CREATE USER IF NOT EXISTS '$NAME'@'%' IDENTIFIED BY '$PW' REQUIRE SSL;
ALTER USER '$NAME'@'%' IDENTIFIED BY '$PW' REQUIRE SSL;
GRANT SELECT, SHOW VIEW, TRIGGER, EVENT, LOCK TABLES ON \`$WPDB\`.* TO '$NAME'@'%';
GRANT PROCESS, SHOW_ROUTINE ON *.* TO '$NAME'@'%';
SQL
  echo "  [OK] $NAME@'%' on database $WPDB (SELECT, SHOW VIEW, TRIGGER, EVENT, LOCK TABLES; PROCESS, SHOW_ROUTINE)"
  G="$(M -e "SHOW GRANTS FOR '$NAME'@'%'" | tr '\n' ' ')"
  if grep -qiE 'ALL PRIVILEGES|INSERT|UPDATE|DELETE|DROP|ALTER|CREATE|SUPER|GRANT OPTION' <<<"$G"; then fail "MySQL $NAME has more than read rights: $G"; fi
  PORT="$(M -e 'SELECT @@port')"
  V="$( { MYSQL_PWD="$PW" mysql --protocol=tcp -h 127.0.0.1 -P "$PORT" -u "$NAME" --ssl-mode=REQUIRED -N -B -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='$WPDB'" 2>&1 || true; } | tail -1)"
  [[ "$V" =~ ^[0-9]+$ ]] || fail "MySQL $NAME login over TLS on 127.0.0.1:$PORT: $V"
  echo "  PASS  MySQL $NAME logs in over TLS (port $PORT) and sees $V tables in $WPDB; it cannot change data"
  unset PW; DONE_ANY=1
else echo "  SKIP  MySQL is not running here"; fi

step "2. PostgreSQL: $NAME (pg_read_all_data, TLS required, database django only)"
if active postgresql && [ -d /etc/postgresql/16/main ]; then
  F="$SEC/postgres-backup.env"; HBA=/etc/postgresql/16/main/pg_hba.conf
  PSQL() { runuser -u postgres -- psql -X -v ON_ERROR_STOP=1 -qtA "$@"; }
  EXISTS="$(PSQL -c "select count(*) from pg_roles where rolname='$NAME'")"
  PW="$(getkv "$F" PG_BACKUP_PASSWORD)"
  if [ "$EXISTS" != 0 ] && [ -z "$PW" ]; then fail "PostgreSQL role $NAME exists but $F is missing: its password is unknown here. Not rotating it silently."; fi
  if [ -z "$PW" ]; then newfile "$F" PG_BACKUP_USER PG_BACKUP_PASSWORD 24; PW="$(getkv "$F" PG_BACKUP_PASSWORD)"; echo "  [OK] password made and kept in $F (0600)"; else echo "  [OK] password from $F"; fi
  # the password goes in on stdin (hex only), never on a command line
  VERB=ALTER; [ "$EXISTS" = 0 ] && VERB=CREATE
  PSQL <<SQL
\set pw '$PW'
$VERB ROLE $NAME LOGIN PASSWORD :'pw';
SQL
  PSQL -c "SET client_min_messages = warning; GRANT pg_read_all_data TO $NAME; GRANT CONNECT ON DATABASE django TO $NAME;"
  echo "  [OK] role $NAME: pg_read_all_data, CONNECT on django (no write rights)"
  MARK='# >>> runshore-customer-backup >>>'
  if ! grep -qF "$MARK" "$HBA"; then
    [ -f "$HBA.bak-runshore-backup" ] || cp -p "$HBA" "$HBA.bak-runshore-backup"
    { echo "$MARK"
      for n in 127.0.0.1/32 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16; do echo "hostssl  django  $NAME  $n  scram-sha-256"; done
      echo "# <<< runshore-customer-backup <<<"; } >> "$HBA"
    PSQL -c "select pg_reload_conf()" >/dev/null
    echo "  [OK] pg_hba.conf: TLS password logins for $NAME to django only (copy kept as pg_hba.conf.bak-runshore-backup); reloaded, not restarted"
  else echo "  [OK] pg_hba.conf already has the backup lines"; fi
  V="$( { PGPASSWORD="$PW" psql -X -qtA "host=127.0.0.1 port=5432 dbname=django user=$NAME sslmode=require" -c "select count(*) from information_schema.tables where table_schema='public'" 2>&1 || true; } | tail -1)"
  [[ "$V" =~ ^[0-9]+$ ]] || fail "PostgreSQL $NAME login over TLS: $V"
  echo "  PASS  PostgreSQL $NAME logs in over TLS and sees $V tables in django (read only)"
  unset PW; DONE_ANY=1
else echo "  SKIP  PostgreSQL 16 is not running here"; fi

step "3. MongoDB: $NAME (built-in backup role, TLS and authentication)"
if active mongod; then
  F="$SEC/mongodb-backup.env"; ADM="$SEC/mongodb-admin.env"; CA=/etc/mongod-runshore/ca.pem
  [ -s "$ADM" ] || fail "MongoDB is running but $ADM is missing: cannot manage users. Nothing changed."
  [ -s "$CA" ] || fail "MongoDB CA $CA not found"
  AU="$(getkv "$ADM" MONGO_ADMIN_USER)"; AP="$(getkv "$ADM" MONGO_ADMIN_PASSWORD)"
  [[ "$AU" =~ ^[A-Za-z0-9_]+$ && "$AP" =~ ^[A-Fa-f0-9]{64}$ ]] || fail "unexpected content in $ADM"
  PW="$(getkv "$F" MONGO_BACKUP_PASSWORD)"
  EXISTS="$( { MONGO_ADMIN_USER="$AU" MONGO_ADMIN_PASSWORD="$AP" MONGO_BACKUP_USER="$NAME" mongosh --nodb --norc --quiet --eval '
const e=process.env; const c=new Mongo("mongodb://"+encodeURIComponent(e.MONGO_ADMIN_USER)+":"+encodeURIComponent(e.MONGO_ADMIN_PASSWORD)+"@127.0.0.1:27017/admin?authSource=admin&tls=true&tlsCAFile='"$CA"'&directConnection=true");
print(c.getDB("admin").getUser(e.MONGO_BACKUP_USER) ? 1 : 0);' 2>&1 || true; } | tail -1)"
  [[ "$EXISTS" =~ ^[01]$ ]] || fail "MongoDB admin login failed: $EXISTS"
  if [ "$EXISTS" = 1 ] && [ -z "$PW" ]; then fail "MongoDB user $NAME exists but $F is missing: its password is unknown here. Not rotating it silently."; fi
  if [ -z "$PW" ]; then newfile "$F" MONGO_BACKUP_USER MONGO_BACKUP_PASSWORD 32; PW="$(getkv "$F" MONGO_BACKUP_PASSWORD)"; echo "  [OK] password made and kept in $F (0600)"; else echo "  [OK] password from $F"; fi
  R="$( { MONGO_ADMIN_USER="$AU" MONGO_ADMIN_PASSWORD="$AP" MONGO_BACKUP_USER="$NAME" MONGO_BACKUP_PASSWORD="$PW" mongosh --nodb --norc --quiet --eval '
const e=process.env, q="?authSource=admin&tls=true&tlsCAFile='"$CA"'&directConnection=true";
const c=new Mongo("mongodb://"+encodeURIComponent(e.MONGO_ADMIN_USER)+":"+encodeURIComponent(e.MONGO_ADMIN_PASSWORD)+"@127.0.0.1:27017/admin"+q), a=c.getDB("admin");
const roles=[{role:"backup",db:"admin"}];
if(a.getUser(e.MONGO_BACKUP_USER)) a.updateUser(e.MONGO_BACKUP_USER,{pwd:e.MONGO_BACKUP_PASSWORD,roles}); else a.createUser({user:e.MONGO_BACKUP_USER,pwd:e.MONGO_BACKUP_PASSWORD,roles});
const b=new Mongo("mongodb://"+encodeURIComponent(e.MONGO_BACKUP_USER)+":"+encodeURIComponent(e.MONGO_BACKUP_PASSWORD)+"@127.0.0.1:27017/admin"+q);
const n=b.getDB("idurar").getCollectionNames().length;
const r=a.getUser(e.MONGO_BACKUP_USER).roles.map(x=>x.role+"@"+x.db).join(",");
print("OK "+n+" "+r);' 2>&1 || true; } | tail -1)"
  case "$R" in "OK "*" backup@admin") echo "  PASS  MongoDB $NAME (role backup) logs in over TLS and sees $(echo "$R" | cut -d' ' -f2) collections in idurar";;
    *) fail "MongoDB $NAME: ${R//$PW/<hidden>}";; esac
  unset PW AP; DONE_ANY=1
else echo "  SKIP  MongoDB is not running here"; fi

echo
[ "$DONE_ANY" = 1 ] || echo "  (no database engine is running here: nothing to do)"
echo "Backup accounts: user $NAME; passwords in $SEC/<engine>-backup.env (0600, never shown)."
echo "DONE"
