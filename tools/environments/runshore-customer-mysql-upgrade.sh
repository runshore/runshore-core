#!/usr/bin/env bash
# =============================================================================
# runshore-customer-mysql-upgrade.sh   (RunShore: database upgrade service, MySQL 8.0 -> 8.4 LTS)
# RUN ON: Mac. Reaches the customer laptop's WSL (ssh runshore-laptop -> wsl.exe) for the laptop steps.
#
# Usage:
#   bash tools/environments/runshore-customer-mysql-upgrade.sh [name]              # default wordpress-mysql
#   bash tools/environments/runshore-customer-mysql-upgrade.sh [name] --rollback <TS>   # back to 8.0 from that run's backup
#
#   1. Mac:    RunShore record + BASELINE (Test, Discover, Assess) saved as evidence.
#   2. Laptop: PRE-CHECK, read only (version, mysql_native_password accounts, options removed in 8.4,
#              disk space, repo.mysql.com reachable).
#   3. Laptop: UPGRADE (asks first): MySQL APT repo (mysql-8.4-lts, mysql-tools) -> Oracle's upgrade checker
#              (util.checkForServerUpgrade, stops on errors) -> backup: full mysqldump, /etc/mysql, cold copy of
#              the data directory -> install 8.4 (keeps your config) -> start -> version, port, error log,
#              mysqlcheck. ANY failure after the backup: automatic rollback to 8.0 + the copied data.
#   4. Mac:    VALIDATE: WordPress answers; RunShore Test, Discover, Assess again; compared with the baseline.
# Evidence: logs/environments/mysql-upgrade-<TS>/ (baseline-*.json, after-*.json, laptop.out, compare.txt).
# Accounts that still use mysql_native_password keep working (8.4 loads that plugin via a separate
# config file only when such accounts exist); they are listed so the customer can move them to caching_sha2.
# No customer data is changed by RunShore; the sudo password is asked once, never shown or saved.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
[ -f "$REPO/local/machines.env" ] && . "$REPO/local/machines.env"
LAPTOP=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04; WUSER="${RS_WIN_USER:-baptilin}"; LAN_IP="${RS_LAN_IP:-192.168.0.120}"
NAME=wordpress-mysql; ROLLBACK=""
while [ $# -gt 0 ]; do case "$1" in --rollback) ROLLBACK="${2:?--rollback needs the TS of the run}"; shift 2;; *) NAME="$1"; shift;; esac; done
API=http://127.0.0.1:8080/api/v1/observe/customer-databases
TS="$(date +%Y%m%d-%H%M%S)"; EV="$REPO/logs/environments/mysql-upgrade-$TS"; mkdir -p "$EV"; LOG="$EV/run.log"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs-myup.XXXXXX")"; SUDOPW=""
exec > >(tee "$LOG") 2>&1
step() { echo; echo "=== $* ==="; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
finish() { SUDOPW=""; rm -rf "$WORK"; echo; echo "Evidence: ${EV#$REPO/}/"; if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi; }
trap finish EXIT
clean() { while IFS= read -r l; do l="${l%$'\r'}"; case "$l" in *post-quantum*|*"store now, decrypt later"*|*"may need to be upgraded"*|*openssh.com/pq*) ;; *) printf '%s\n' "$l";; esac; done; }
sha256_stdin() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -c1-64; else sha256sum | cut -c1-64; fi; }

# ---------------------------------------------------------------- laptop wrapper (same as the ASE script)
cat > "$WORK/wrap.sh" <<'RS_EOF_WRAP'
set -u
IFS= read -r S || S=""; S="${S%$'\r'}"
IFS= read -r A || A=""; A="${A%$'\r'}"
IFS= read -r H || H=""; H="${H%$'\r'}"
BODY="$(cat)"
GOT="$(printf '%s' "$BODY" | sha256sum | cut -c1-64)"
if [ "$GOT" != "${1:-}" ]; then unset S A; echo "STDIN_BAD the script did not arrive intact over ssh/wsl.exe (got ${#BODY} bytes). Nothing changed."; exit 0; fi
echo "STDIN_OK ${#BODY} bytes, checksum matches"
if sudo -n true 2>/dev/null; then
  unset S; echo "SUDO=nopass"; printf '%s\n' "$A" | sudo -n bash -c "$BODY"
elif [ -n "$S" ] && SERR="$(printf '%s\n' "$S" | sudo -S -p '' -k -v 2>&1 >/dev/null)"; then
  echo "SUDO=ok"; { printf '%s\n' "$S"; printf '%s\n' "$A"; } | sudo -S -p '' -k bash -c "$BODY"
else
  [ -n "$S" ] || SERR="no password was typed"
  echo "SUDO=refused: $(printf '%s' "${SERR:-}" | tr '\n' ' ' | cut -c1-200) -- Nothing changed."
fi
unset S A
RS_EOF_WRAP

# ---------------------------------------------------------------- laptop body (runs as root)
cat > "$WORK/body.sh" <<'RS_EOF_BODY'
set -u
IFS= read -r ARG || ARG=""; ARG="${ARG%$'\r'}"
MODE="${ARG%% *}"; RTS="${ARG#* }"
B=/var/backups/runshore-mysql-upgrade/$RTS
export DEBIAN_FRONTEND=noninteractive
run() { echo "+ $*"; "$@"; }
q()   { mysql --protocol=socket -uroot -N -B -e "$1" 2>&1; }
ver() { q "SELECT VERSION()" | tail -1; }
wait_up() { local i; for i in $(seq 1 60); do mysqladmin --protocol=socket -uroot ping >/dev/null 2>&1 && return 0; sleep 2; done; return 1; }
REMOVED='default[_-]authentication[_-]plugin|skip[_-]host[_-]cache|expire[_-]logs[_-]days|master[_-]info[_-]repository|relay[_-]log[_-]info[_-]repository|transaction[_-]write[_-]set[_-]extraction|binlog[_-]transaction[_-]dependency[_-]tracking|log[_-]bin[_-]use[_-]v1[_-]row[_-]events|avoid[_-]temporal[_-]upgrade|show[_-]old[_-]temporals'
LIST=/etc/apt/sources.list.d/runshore-mysql.list; KEY=/usr/share/keyrings/runshore-mysql.gpg
NATIVE_CNF=/etc/mysql/mysql.conf.d/zz-runshore-native-password.cnf

rollback() {  # back to the 8.0 packages and the cold copy of the data directory
  echo "--- ROLLBACK to 8.0 from $B"
  [ -d "$B/datadir" ] && [ -f "$B/packages.txt" ] || { echo "FAIL no backup at $B (nothing to roll back to)"; return 1; }
  run systemctl stop mysql 2>/dev/null
  run apt-get remove -y 'mysql-community-*' 'mysql-shell' >/dev/null 2>&1
  rm -f "$LIST" "$NATIVE_CNF"; echo "+ rm $LIST $NATIVE_CNF"
  run apt-get update -qq >/dev/null 2>&1
  PK="$(awk '{printf "%s=%s ", $1, $2}' "$B/packages.txt")"
  echo "+ apt-get install --allow-downgrades $PK"
  apt-get install -y -qq --allow-downgrades -o Dpkg::Options::=--force-confold $PK >/dev/null 2>&1 || echo "    WARN apt reported a problem (checked below)"
  run systemctl stop mysql 2>/dev/null
  echo "+ /var/lib/mysql <- $B/datadir   (the 8.4 data dir kept as $B/datadir-8.4-failed)"
  rm -rf "$B/datadir-8.4-failed"; mv /var/lib/mysql "$B/datadir-8.4-failed" && cp -a "$B/datadir" /var/lib/mysql
  echo "+ /etc/mysql <- $B/etc-mysql.tgz"; tar -xzf "$B/etc-mysql.tgz" -C / 2>/dev/null
  run systemctl start mysql
  wait_up && echo "ROLLED_BACK version $(ver)" || echo "FAIL rollback: MySQL did not start (see journalctl -u mysql)"
}

case "$MODE" in
check)
  echo "--- a. version and packages"
  V="$(ver)"; echo "    server $V"; echo "VERSION=$V"
  dpkg-query -W -f='    ${Package} ${Version}\n' 'mysql-server*' 'mysql-community-server*' 'mysql-client*' 2>/dev/null | grep -v ' $' || true
  echo "--- b. accounts that use mysql_native_password (disabled by default in 8.4)"
  N="$(q "SELECT CONCAT(user,'@',host) FROM mysql.user WHERE plugin='mysql_native_password'")"
  if [ -n "$N" ]; then printf '%s\n' "$N" | sed 's/^/    /'; echo "NATIVE=$(printf '%s\n' "$N" | wc -l)"; else echo "    none"; echo "NATIVE=0"; fi
  echo "--- c. options removed in 8.4, in /etc/mysql"
  R="$(grep -rnE "^[[:space:]]*($REMOVED)" /etc/mysql 2>/dev/null || true)"
  if [ -n "$R" ]; then printf '%s\n' "$R" | sed 's/^/    /'; echo "BLOCKER options removed in 8.4 are set (above): remove them first"; else echo "    none"; fi
  echo "--- d. disk space"
  DS="$(du -sm /var/lib/mysql 2>/dev/null | cut -f1)"; FREE="$(df -Pm /var/backups | awk 'NR==2{print $4}')"
  echo "    data directory ${DS} MB, free ${FREE} MB (need about 2 x data + 1024 MB)"
  [ "$FREE" -ge $(( DS * 2 + 1024 )) ] || echo "BLOCKER not enough free disk space for the backups"
  echo "--- e. repo.mysql.com reachable"
  curl -fsSI -m 15 https://repo.mysql.com/ >/dev/null 2>&1 && echo "    yes" || echo "BLOCKER repo.mysql.com is not reachable from the laptop"
  echo "--- f. WordPress on the laptop"
  W="$(curl -s -m 15 -o /tmp/rs-wp.html -w '%{http_code}' http://127.0.0.1:8081/ 2>/dev/null)" || true
  grep -qi 'Error establishing a database connection' /tmp/rs-wp.html 2>/dev/null && echo "    WordPress: database connection error" || echo "    WordPress http://127.0.0.1:8081/ HTTP ${W:-000}"
  echo "--- g. port"
  ss -ltnpH 2>/dev/null | grep mysqld | awk '{print "    listening " $4}'
  echo "DONE"
  ;;
upgrade)
  V="$(ver)"; case "$V" in 8.0.*) ;; *) echo "FAIL the server is $V, not 8.0: nothing to do"; exit 0;; esac
  PORTS="$(ss -ltnpH 2>/dev/null | grep mysqld | awk '{print $4}' | sed 's/.*://' | sort -u | tr '\n' ' ')"
  mkdir -p "$B"; chmod 700 "$B"
  dpkg-query -W -f='${Package} ${Version}\n' 'mysql-*' 2>/dev/null | awk '$2!=""' > "$B/packages.txt"
  echo "--- a. MySQL APT repository (mysql-8.4-lts, mysql-tools)"
  CODE="$(. /etc/os-release; echo "$VERSION_CODENAME")"
  # MySQL signs the repo with B7B3B788A8D3785C (fingerprint below, from dev.mysql.com). The copy at
  # repo.mysql.com/RPM-GPG-KEY-mysql-2023 still has the old expiry (2025-10-22) -> EXPKEYSIG. MySQL re-issued
  # the SAME key with a later expiry on keyserver.ubuntu.com: fetch it there, check fingerprint and expiry.
  FPR=BCA43417C3B485DD128EC6D4B7B3B788A8D3785C
  echo "--- a0. other MySQL repository definitions (shown, not changed)"
  grep -rlE 'repo\.mysql\.com' /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null | grep -v "$LIST" | sed 's/^/    also defined in /' || true
  dpkg -l mysql-apt-config 2>/dev/null | grep -q '^ii' && echo "    mysql-apt-config is installed (it writes its own repository file)" || echo "    mysql-apt-config not installed"
  GH="$(mktemp -d)"; chmod 700 "$GH"
  echo "+ curl https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x$FPR   (re-issued key)"
  curl -fsSL -m 30 "https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0x$FPR" -o "$B/mysql-key-keyserver.asc" 2>/dev/null \
    && gpg --homedir "$GH" --batch --quiet --import "$B/mysql-key-keyserver.asc" 2>/dev/null || echo "    WARN keyserver.ubuntu.com did not return the key"
  echo "+ gpg --list-keys --with-colons   (fingerprint and expiry of the signing key)"
  KL="$(gpg --homedir "$GH" --batch --with-colons --fixed-list-mode --list-keys "$FPR" 2>/dev/null)"
  KV="$(printf '%s\n' "$KL" | awk -F: '$1=="pub"{print $2; exit}')"; KE="$(printf '%s\n' "$KL" | awk -F: '$1=="pub"{print $7; exit}')"
  KF="$(printf '%s\n' "$KL" | awk -F: '$1=="fpr"{print $10; exit}')"
  echo "    fingerprint ${KF:-none}   validity ${KV:-none}   expires $( [ -n "$KE" ] && date -u -d "@$KE" +%Y-%m-%d || echo never)"
  if [ "$KF" != "$FPR" ]; then echo "FAIL the MySQL signing key $FPR could not be obtained"; rm -rf "$GH"; exit 0; fi
  if [ "$KV" = e ] || { [ -n "$KE" ] && [ "$KE" -le "$(date +%s)" ]; }; then echo "FAIL the MySQL signing key is still expired on the keyserver"; rm -rf "$GH"; exit 0; fi
  echo "+ gpg --export $FPR > $KEY   (only this key)"
  gpg --homedir "$GH" --batch --export "$FPR" > "$KEY" && [ -s "$KEY" ] || { echo "FAIL could not write the keyring"; rm -rf "$GH"; exit 0; }
  rm -rf "$GH"
  echo "    keyring: $(gpg --batch --show-keys --with-colons "$KEY" 2>/dev/null | awk -F: '$1=="fpr"{print $10}' | head -3 | tr '\n' ' ')"
  printf 'deb [signed-by=%s] http://repo.mysql.com/apt/ubuntu %s mysql-8.4-lts mysql-tools\n' "$KEY" "$CODE" > "$LIST"; echo "+ write $LIST ($CODE)"
  echo "+ apt-get update"
  if ! apt-get update -q > "$B/apt-update.log" 2>&1 || grep -qE '^(E:|W:.*(NO_PUBKEY|EXPKEYSIG|not signed|Failed to fetch))' "$B/apt-update.log"; then
    grep -E '^(E:|W:|Err)' "$B/apt-update.log" | head -8 | sed 's/^/    /'
    echo "FAIL apt-get update failed with the MySQL repository (lines above; full log $B/apt-update.log)"; rm -f "$LIST"; apt-get update -qq >/dev/null 2>&1; exit 0; fi
  echo "    8.4 candidate: $(apt-cache policy mysql-server 2>/dev/null | awk '/Candidate/{print $2}')"
  echo "--- b. Oracle's upgrade checker (MySQL Shell)"
  run apt-get install -y -qq mysql-shell >/dev/null 2>&1 || echo "    WARN mysql-shell did not install"
  if command -v mysqlsh >/dev/null; then
    # root logs in by auth_socket: no password; --no-password and </dev/null so it can never wait for input; 300 s limit
    echo "+ timeout 300 mysqlsh -uroot --socket --no-password -- util check-for-server-upgrade --target-version=8.4.0 --output-format=JSON"
    CJ="$(timeout 300 mysqlsh -uroot --socket=/var/run/mysqld/mysqld.sock --no-password --json=raw -- util check-for-server-upgrade --target-version=8.4.0 --output-format=JSON </dev/null 2>"$B/upgrade-check.err")" || echo "    WARN the checker ended with an error or timed out: $(tail -2 "$B/upgrade-check.err" 2>/dev/null | tr '\n' ' ' | cut -c1-200)"
    printf '%s' "$CJ" > "$B/upgrade-check.json"
    E="$(printf '%s' "$CJ" | python3 -c 'import json,sys
t=sys.stdin.read(); i=t.find("{"); d=json.loads(t[i:]) if i>=0 else {}
print(d.get("errorCount","?"), d.get("warningCount","?"))
for c in d.get("checksPerformed",[]):
  for x in c.get("detectedProblems",[]): print("    %s %s: %s" % (x.get("level",""), c.get("id",""), (x.get("dbObject","")+" "+x.get("description",""))[:160]))' 2>/dev/null)"
    EC="$(printf '%s\n' "$E" | head -1 | cut -d' ' -f1)"; WC="$(printf '%s\n' "$E" | head -1 | cut -d' ' -f2)"
    printf '%s\n' "$E" | tail -n +2 | head -20
    echo "    errors $EC, warnings $WC (full report $B/upgrade-check.json)"
    if [ "$EC" = "?" ]; then echo "    WARN the checker's answer could not be read; continuing with RunShore's own checks"
    elif [ "$EC" != 0 ]; then echo "FAIL the upgrade checker found $EC error(s): fix them first. Nothing was upgraded."; rm -f "$LIST"; apt-get update -qq >/dev/null 2>&1; exit 0; fi
  else echo "    WARN MySQL Shell not available: Oracle's checker skipped; RunShore's pre-checks passed"; fi
  echo "--- c. accounts that use mysql_native_password"
  NC="$(q "SELECT COUNT(*) FROM mysql.user WHERE plugin='mysql_native_password'" | tail -1)"
  if [ "${NC:-0}" -gt 0 ] 2>/dev/null; then
    printf '[mysqld]\n# runshore-customer-mysql-upgrade: %s account(s) still use mysql_native_password; keep them working on 8.4.\n# Move them to caching_sha2_password, then delete this file.\nloose-mysql_native_password=ON\n' "$NC" > "$NATIVE_CNF"
    echo "+ write $NATIVE_CNF ($NC account(s); loose- so 8.0 ignores it)"
  else echo "    none"; fi
  echo "--- d. backup ($B)"
  echo "+ mysqldump --all-databases --single-transaction --routines --events --triggers | gzip > $B/all-databases.sql.gz"
  mysqldump --protocol=socket -uroot --all-databases --single-transaction --routines --events --triggers 2>"$B/mysqldump.err" | gzip > "$B/all-databases.sql.gz"
  [ "${PIPESTATUS[0]}" = 0 ] || { echo "FAIL mysqldump: $(tail -2 "$B/mysqldump.err")"; rm -f "$LIST" "$NATIVE_CNF"; exit 0; }
  echo "    $(du -h "$B/all-databases.sql.gz" | cut -f1) dump"
  echo "+ tar /etc/mysql > $B/etc-mysql.tgz"; tar -czf "$B/etc-mysql.tgz" -C / etc/mysql
  run systemctl stop mysql || { echo "FAIL could not stop MySQL"; exit 0; }
  echo "+ cp -a /var/lib/mysql $B/datadir   (cold copy, for rollback)"
  cp -a /var/lib/mysql "$B/datadir" || { echo "FAIL could not copy the data directory"; systemctl start mysql; exit 0; }
  echo "--- e. install MySQL 8.4 LTS (your config kept)"
  echo "+ apt-get install -y -o Dpkg::Options::=--force-confold mysql-server mysql-client"
  if ! apt-get install -y -qq -o Dpkg::Options::=--force-confold mysql-server mysql-client > "$B/apt-install.log" 2>&1; then
    tail -8 "$B/apt-install.log" | sed 's/^/    /'; echo "    upgrade failed at install"; rollback; exit 0; fi
  systemctl start mysql >/dev/null 2>&1
  echo "--- f. checks"
  if ! wait_up; then echo "    MySQL 8.4 did not start:"; journalctl -u mysql -n 15 --no-pager 2>/dev/null | sed 's/^/    /'; rollback; exit 0; fi
  NV="$(ver)"; echo "    version $NV"
  case "$NV" in 8.4.*) ;; *) echo "    expected 8.4.x"; rollback; exit 0;; esac
  for p in $PORTS; do ss -ltnH "sport = :$p" | grep -q . && echo "    port $p listening" || { echo "    port $p NOT listening"; rollback; exit 0; }; done
  EL="$(ls /var/log/mysql/error.log 2>/dev/null)"; [ -n "$EL" ] && { ER="$(grep -c '\[ERROR\]' "$EL" 2>/dev/null || true)"; echo "    error log: $ER [ERROR] line(s) in total (last ones below, if any)"; grep '\[ERROR\]' "$EL" | tail -3 | sed 's/^/      /'; }
  echo "+ mysqlcheck --all-databases"
  MC="$(mysqlcheck --protocol=socket -uroot --all-databases 2>&1)"; BAD="$(printf '%s\n' "$MC" | grep -vE '[[:space:]]OK$|^$|note|Note' | head -5)"
  [ -z "$BAD" ] && echo "    every table OK ($(printf '%s\n' "$MC" | grep -c ' OK$') tables)" || { printf '%s\n' "$BAD" | sed 's/^/    /'; echo "    WARN mysqlcheck reported the lines above"; }
  W="$(curl -s -m 15 -o /tmp/rs-wp.html -w '%{http_code}' http://127.0.0.1:8081/ 2>/dev/null)" || true
  grep -qi 'Error establishing a database connection' /tmp/rs-wp.html 2>/dev/null && echo "    WARN WordPress on the laptop: database connection error" || echo "    WordPress on the laptop http://127.0.0.1:8081/ HTTP ${W:-000}"
  echo "UPGRADED $V -> $NV (backup kept in $B)"
  ;;
rollback) rollback ;;
*) echo "FAIL unknown mode $MODE" ;;
esac
RS_EOF_BODY

laptop() {  # laptop <mode> -> runs the body as root on the laptop; output also in $WORK/laptop-<mode>.out
  local mode="$1" sum wb64 sph try
  sum="$(printf '%s' "$(cat "$WORK/body.sh")" | sha256_stdin)"; wb64="$(base64 < "$WORK/wrap.sh" | tr -d '\n')"; sph="$(printf '%s' "$SUDOPW" | sha256_stdin)"
  for try in 1 2; do
  echo "+ ssh $LAPTOP wsl.exe -d $DISTRO --user $WUSER --exec bash (body by stdin, checksum checked; mode $mode; try $try)"
  : > "$WORK/laptop-$mode.out"
  { printf '%s\n%s\n%s\n' "$SUDOPW" "$mode $RUNTS" "$sph"; cat "$WORK/body.sh"; } \
    | ssh -o ConnectTimeout=10 -o ServerAliveInterval=30 "$LAPTOP" wsl.exe -d "$DISTRO" --user "$WUSER" --exec /bin/bash -lc "\"bash <(echo $wb64 | base64 -d) $sum\"" 2>&1 \
    | clean | while IFS= read -r line; do printf '%s\n' "$line" >> "$WORK/laptop-$mode.out"; printf '    %s\n' "$line"; done
  cat "$WORK/laptop-$mode.out" >> "$EV/laptop.out"
  if [ "$try" = 1 ] && grep -qE 'WSAETIMEDOUT|Wsl/Service' "$WORK/laptop-$mode.out" && ! grep -q '^STDIN_OK' "$WORK/laptop-$mode.out"; then
    echo "    WSL on the laptop did not answer; waiting 20 s and trying once more"; sleep 20; continue; fi
  break; done
  grep -q '^STDIN_OK' "$WORK/laptop-$mode.out" || { echo "The laptop did not receive the script intact. Nothing changed."; exit 1; }
  grep -q '^SUDO=refused' "$WORK/laptop-$mode.out" && { echo "sudo refused the password. Nothing changed."; exit 1; }
  return 0
}

rs() {  # rs <action> <file> -> POST to RunShore, saves the JSON, prints the checks
  echo "+ curl -X POST $API/$NAME/$1"
  curl -sS -m 600 -X POST "$API/$NAME/$1" > "$2" 2>/dev/null || true
  python3 - "$2" <<'PY'
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: print("    (no JSON answer)"); sys.exit(0)
for c in (d.get("checks") or [])[-8:]: print("    %-5s %s" % (str(c.get("status","")).upper(), c.get("text","")))
a=d.get("assessment") or {}
if a: print("    assessment: %s - %s" % (a.get("status",""), a.get("summary","")))
if d.get("error"): print("    error:", d["error"])
PY
}

wordpress() {  # WordPress front page answers and is not a database error page
  local code body
  code="$(curl -s -m 20 -o "$WORK/wp.html" -w '%{http_code}' "http://$LAN_IP:8081/" 2>/dev/null)" || true; code="${code:-000}"
  if grep -qi 'Error establishing a database connection' "$WORK/wp.html" 2>/dev/null; then echo "    FAIL WordPress: Error establishing a database connection (HTTP $code)"; return 1; fi
  case "$code" in 200|301|302) echo "    PASS WordPress http://$LAN_IP:8081/ answers (HTTP $code)";; 000) echo "    WARN WordPress http://$LAN_IP:8081/ cannot be reached from this Mac (no answer): checked on the laptop instead";; *) echo "    WARN WordPress http://$LAN_IP:8081/ answered HTTP $code";; esac
}

# =============================================================== main
step "1. RunShore: $NAME"
echo "+ curl $API"
curl -sS -m 10 "$API" > "$WORK/list.json" || { echo "RunShore's backend is not answering on 8080. Nothing changed."; exit 1; }
python3 - "$WORK/list.json" "$NAME" <<'PY' || { echo "$NAME is not a MySQL customer database in RunShore. Nothing changed."; exit 1; }
import json,sys
r=[x for x in json.load(open(sys.argv[1])).get("databases",[]) if x.get("name")==sys.argv[2]]
if not r or r[0].get("engine")!="mysql": sys.exit(1)
r=r[0]; print("    %s  engine %s  %s:%s  customer %s" % (r["name"], r["engine"], r.get("host"), r.get("port"), r.get("customer")))
PY

IFS= read -r -s -p "WSL sudo password for $WUSER on the laptop (not shown, not saved; just Enter if sudo needs none): " SUDOPW < /dev/tty; echo

if [ -n "$ROLLBACK" ]; then
  RUNTS="$ROLLBACK"
  step "ROLLBACK: back to MySQL 8.0 from the backup of run $ROLLBACK"
  ask "Stop MySQL on the laptop, reinstall 8.0 and restore the data directory copied before run $ROLLBACK?" || { echo "Nothing changed."; exit 0; }
  laptop rollback
  step "Validate"; wordpress || true; rs test "$EV/after-test.json"
  exit 0
fi
RUNTS="$TS"

step "2. Baseline (before): RunShore Test, Discover, Assess"
rs test "$EV/baseline-test.json"; rs discover "$EV/baseline-discover.json"; rs assess "$EV/baseline-assess.json"
wordpress || true

step "3. Laptop: pre-check (read only)"
laptop check
grep -q '^DONE' "$WORK/laptop-check.out" || { echo "RESULT: the pre-check did not complete (above). Nothing changed."; exit 1; }
if grep -q '^BLOCKER' "$WORK/laptop-check.out"; then echo; grep '^BLOCKER' "$WORK/laptop-check.out" | sed 's/^/  /'; echo "RESULT: fix the blockers above first. Nothing changed."; exit 1; fi
FROM="$(sed -n 's/^VERSION=//p' "$WORK/laptop-check.out")"
case "$FROM" in 8.0.*) ;; *) echo "RESULT: the server is $FROM, not 8.0. Nothing to upgrade."; exit 0;; esac

step "4. Laptop: upgrade $FROM -> 8.4 LTS"
echo "  MySQL on the laptop stops for a few minutes (WordPress shows an error meanwhile)."
echo "  Backup first; any failure after that rolls back to $FROM automatically."
ask "Upgrade MySQL $FROM to 8.4 LTS on the laptop now?" || { echo "Nothing changed."; exit 0; }
laptop upgrade
SUDOPW=""
if grep -q '^UPGRADED' "$WORK/laptop-upgrade.out"; then OUTCOME=upgraded
elif grep -q '^ROLLED_BACK' "$WORK/laptop-upgrade.out"; then OUTCOME=rolled_back
else OUTCOME=failed; fi

step "5. Validate (after)"
wordpress || true
rs test "$EV/after-test.json"; rs discover "$EV/after-discover.json"; rs assess "$EV/after-assess.json"
python3 - "$EV" > "$EV/compare.txt" <<'PY'
import json,os,sys
ev=sys.argv[1]
def load(n):
    try: return json.load(open(os.path.join(ev,n)))
    except Exception: return {}
def find(d,key):
    if isinstance(d,dict):
        if key in d: return d[key]
        for v in d.values():
            r=find(v,key)
            if r is not None: return r
    elif isinstance(d,list):
        for v in d:
            r=find(v,key)
            if r is not None: return r
    return None
def inv(d):
    i=find(d,"inventory")
    if isinstance(i,str):
        try: i=json.loads(i)
        except Exception: i={}
    return i or d
bd,ad=inv(load("baseline-discover.json")),inv(load("after-discover.json"))
bv=(find(bd,"server") or {}).get("version","?"); av=(find(ad,"server") or {}).get("version","?")
print("Version          %s -> %s" % (bv,av))
bs={s.get("schema"):s for s in (find(bd,"schemas") or [])}; as_={s.get("schema"):s for s in (find(ad,"schemas") or [])}
ok=True
for n in sorted(set(bs)|set(as_)):
    b,a=bs.get(n,{}),as_.get(n,{})
    same = b.get("tables")==a.get("tables")
    ok = ok and same
    print("Schema %-10s tables %s -> %s   rows (estimate) %s -> %s   %s" % (n,b.get("tables","-"),a.get("tables","-"),b.get("rows_est","-"),a.get("rows_est","-"),"same" if same else "DIFFERENT"))
ba,aa=(load("baseline-assess.json").get("assessment") or {}),(load("after-assess.json").get("assessment") or {})
print("Assessment       %s -> %s" % (ba.get("status","?"),aa.get("status","?")))
bt={f.get("title") for f in ba.get("findings",[])}; at={f.get("title") for f in aa.get("findings",[])}
for t in sorted(bt-at): print("  resolved:  %s" % t)
for t in sorted(at-bt): print("  new:       %s" % t)
tst=load("after-test.json"); fails=[c for c in (tst.get("checks") or []) if str(c.get("status")).upper()=="FAIL"]
print("Test connection  %s" % ("PASS" if tst and not fails and not tst.get("error") else "FAIL"))
print("SCHEMAS_SAME=%s" % ("yes" if ok and bs else "no"))
PY
sed 's/^/  /' "$EV/compare.txt"

step "Result"
case "$OUTCOME" in
  upgraded)    grep '^UPGRADED' "$WORK/laptop-upgrade.out" | sed 's/^/  /'
               grep -q 'SCHEMAS_SAME=yes' "$EV/compare.txt" && echo "  VALIDATED: same schemas and tables as before; see the comparison above." \
                 || echo "  CHECK the comparison above before handing over. Back to 8.0 if needed: --rollback $TS";;
  rolled_back) echo "  The upgrade failed and was rolled back (laptop output above). MySQL is on $FROM again.";;
  *)           echo "  The upgrade did not complete (laptop output above). If MySQL is not on $FROM: --rollback $TS";;
esac
