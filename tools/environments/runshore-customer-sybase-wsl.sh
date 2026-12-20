#!/usr/bin/env bash
# =============================================================================
# runshore-customer-sybase-wsl.sh
# RUN ON: Mac (any Terminal). Reaches the Windows laptop itself (ssh runshore-laptop,
#   WSL RunShore-Ubuntu-24.04). Asks for your WSL sudo password once (not shown, not saved).
#
# The customer site's SAP ASE (the database of the Customer Orders Spring Boot app), on the laptop.
# No Docker and no SAP installer: version 1's saved, installed ASE image already holds it.
#   1. Mac -> laptop: the image's ASE layer (2.1 GB) to ~/.runshore-customer/ase-layer.tar,
#      skipped when it is already there; checked by its SHA-256 (the layer's own name).
#   Laptop (WSL, as root, only after you agree):
#   2. /opt/sap from that layer; user sybase owns it; libaio.so.1 link (Ubuntu 24.04 names it
#      libaio.so.1t64).
#   3. /opt/sap/runshore-ase-start.sh (writes the interfaces file with 127.0.0.1 and WSL's current
#      address, port 5000; Backup Server 5001) and systemd service runshore-ase; started.
#   4. As sa (password from db-platform/sybase/image/response-file.txt on this Mac, sent on stdin,
#      never shown): monitoring switched on (the settings version 1's New Relic registration sets);
#      devices and database runshore_app (version 1's sizes); logins runshore_app (SELECT grants
#      on application tables, plus oper_role for ASE dump operations), runshore_workload (orders
#      writes only), runshore_monitor (mon_role only -- no sa_role or sso_role).
#      New passwords are made on the laptop and kept only in ~/.runshore-customer/sybase-*.env (0600).
#   Windows: port forward 5000 and firewall rule (tools/environments/runshore-customer-site-expose.sh).
# Not yet: TLS for ASE (its own step: certificate + restart), the Spring Boot app, RunShore's Sybase
# adapter, New Relic and Splunk registration.
# Idempotent: a second run changes nothing that is already right. Nothing committed.
# Output logged under logs/environments/ and copied to the clipboard.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LAPTOP=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04; PORT=5000
IMAGE="$REPO/software/sybase/images/sybase-ase-installed.tar"
LAYER_SHA=c4629a248b63f8f7b43aeff5d7f73b75d16031e2284200991aa841b676606407
RESPONSE="$REPO/db-platform/sybase/image/response-file.txt"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/environments/customer-sybase-wsl-$TS.log"; mkdir -p "$(dirname "$LOG")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs-csyb.XXXXXX")"
SUDOPW=""; SAPW=""
exec > >(tee "$LOG") 2>&1
step() { echo; echo "=== $* ==="; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
finish() { SUDOPW=""; SAPW=""; rm -rf "$WORK"; echo; echo "Log: ${LOG#$REPO/}"; if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi; }
trap finish EXIT
clean() { while IFS= read -r l; do l="${l%$'\r'}"; case "$l" in *post-quantum*|*"store now, decrypt later"*|*"may need to be upgraded"*|*openssh.com/pq*) ;; *) printf '%s\n' "$l";; esac; done; }
sha256_stdin() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -c1-64; else sha256sum | cut -c1-64; fi; }

# ----------------------------------------------------------------- laptop wrapper (WSL user)
cat > "$WORK/wrap.sh" <<'RS_EOF_WRAP'
# stdin: line 1 sudo password, line 2 sa password, line 3 sudo password fingerprint, then the body.
# $1 = sha256 of the body (checked before anything runs).
set -u
IFS= read -r S || S=""; S="${S%$'\r'}"
IFS= read -r A || A=""; A="${A%$'\r'}"
IFS= read -r H || H=""; H="${H%$'\r'}"
BODY="$(cat)"
if [ -n "$S" ]; then
  if [ "$(printf '%s' "$S" | sha256sum | cut -c1-64)" = "$H" ]; then echo "PASSWORD_INTACT yes (what you typed on the Mac arrived unchanged)"
  else echo "PASSWORD_INTACT no (the typed password was changed on the way: a non-ASCII character such as a pound sign?)"; fi
fi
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

# ----------------------------------------------------------------- laptop body (WSL, root)
cat > "$WORK/body.sh" <<'RS_EOF_BODY'
# ---- runs INSIDE WSL as root (one sudo call). stdin: line 1 = the sa password ----
set -u
IFS= read -r SAPW || SAPW=""; SAPW="${SAPW%$'\r'}"
[ -n "$SAPW" ] || { echo "FAIL the sa password did not arrive"; exit 0; }
x() { echo "+ $*"; "$@"; }
step() { echo; echo "--- $*"; }
fail() { echo "FAIL $*"; exit 0; }
U="${SUDO_USER:-root}"; UHOME="$(getent passwd "$U" | cut -d: -f6)"; [ -n "$UHOME" ] || UHOME=/root
CUST="$UHOME/.runshore-customer"; LAYER="$CUST/ase-layer.tar"; SQLD="$UHOME/runshore-v2/apps/sybase-java/sql"
SAP=/opt/sap; DS=$SAP/ASE-16_1/bin/dataserver; PORT=5000
mkdir -p "$CUST"; chown "$U" "$CUST"; chmod 700 "$CUST"
newpw() { tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 24; }
port_up() { ss -ltnH "sport = :$1" 2>/dev/null | grep -q .; }

step "1. ASE files ($SAP)"
if [ -x "$DS" ]; then echo "    already in place ($DS)"
else
  [ -f "$LAYER" ] || fail "$LAYER is missing"
  STAGE=/var/tmp/runshore-ase-stage; rm -rf "$STAGE"; mkdir -p "$STAGE"
  echo "+ tar -xf $LAYER -C $STAGE   (2.1 GB: a few minutes)"
  tar -xf "$LAYER" -C "$STAGE" 2>&1 | tail -3 || true
  [ -x "$STAGE/opt/sap/ASE-16_1/bin/dataserver" ] || fail "the layer holds no opt/sap/ASE-16_1/bin/dataserver"
  find "$STAGE/opt/sap" -name '.wh.*' -delete 2>/dev/null || true
  x mv "$STAGE/opt/sap" "$SAP"; x rm -rf "$STAGE"
fi
[ -f "$SAP/SYBASE.sh" ] && [ -f "$SAP/data/master.dat" ] && [ -f "$SAP/ASE-16_1/install/RUN_SYBASE" ] || fail "the ASE install in $SAP is incomplete"
ISQL="$(ls -d $SAP/OCS-16_*/bin/isql 2>/dev/null | head -1)"; [ -x "$ISQL" ] || fail "isql not found under $SAP/OCS-16_*"
echo "    dataserver, master device, RUN_SYBASE and isql present"

step "2. User sybase, ownership, libraries"
id sybase >/dev/null 2>&1 || x useradd --system --create-home --home-dir /home/sybase --shell /bin/bash sybase
if [ "$(stat -c %U "$SAP/data/master.dat")" != sybase ]; then x chown -R sybase:sybase "$SAP"; else echo "    $SAP already owned by sybase"; fi
LIBD=/usr/lib/x86_64-linux-gnu
if [ ! -e "$LIBD/libaio.so.1" ] && [ -e "$LIBD/libaio.so.1t64" ]; then x ln -s libaio.so.1t64 "$LIBD/libaio.so.1"; x ldconfig; else echo "    libaio.so.1 present"; fi
# SAP's own libraries (libsapcrypto, ...) are found through SYBASE.sh's LD_LIBRARY_PATH, as at start-up
MISSING="$(bash -c ". $SAP/SYBASE.sh >/dev/null 2>&1; ldd $DS" 2>/dev/null | awk '/not found/ {print $1}' | tr '\n' ' ')"
[ -z "$MISSING" ] || fail "dataserver needs libraries that are missing: $MISSING"
echo "    dataserver: all libraries found"

step "3. Start script and service runshore-ase"
cat > "$SAP/runshore-ase-start.sh" <<'RS_START'
#!/bin/bash
# RunShore customer site: SAP ASE "SYBASE" on 127.0.0.1 and this WSL's current address, port 5000.
# The interfaces file is rewritten at every start (WSL's address can change after a restart).
set -e
IP="$(ip -4 -o addr show eth0 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -1)"
{
  printf '\nSYBASE\n\tmaster tcp ether 127.0.0.1 5000\n'
  [ -n "$IP" ] && printf '\tmaster tcp ether %s 5000\n' "$IP"
  printf '\tquery tcp ether 127.0.0.1 5000\n\n\nSYBASE_BS\n\tmaster tcp ether 127.0.0.1 5001\n\tquery tcp ether 127.0.0.1 5001\n\n'
} > /opt/sap/interfaces
. /opt/sap/SYBASE.sh
export LANG=C LC_ALL=C
exec /bin/sh /opt/sap/ASE-16_1/install/RUN_SYBASE
RS_START
x chmod 755 "$SAP/runshore-ase-start.sh"; chown sybase:sybase "$SAP/runshore-ase-start.sh"
UNIT=/etc/systemd/system/runshore-ase.service
cat > "$UNIT.new" <<'RS_UNIT'
[Unit]
Description=RunShore customer site: SAP ASE SYBASE (port 5000)
After=network-online.target
[Service]
User=sybase
Group=sybase
ExecStart=/opt/sap/runshore-ase-start.sh
TimeoutStopSec=60
LimitNOFILE=65536
[Install]
WantedBy=multi-user.target
RS_UNIT
if cmp -s "$UNIT.new" "$UNIT"; then rm -f "$UNIT.new"; echo "    $UNIT unchanged"; else x mv "$UNIT.new" "$UNIT"; x systemctl daemon-reload; fi
x systemctl enable runshore-ase >/dev/null 2>&1 || true
if port_up $PORT; then echo "    ASE already listening on $PORT"
else
  x systemctl start runshore-ase
  t=0; while [ $t -lt 180 ]; do port_up $PORT && break; sleep 3; t=$((t + 3)); [ $((t % 15)) -eq 0 ] && echo "    ... ASE not listening on $PORT yet (${t}s of 180s)"; done
  if ! port_up $PORT; then
    echo "    errorlog ($SAP/ASE-16_1/install/SYBASE.log), last lines:"; tail -15 "$SAP/ASE-16_1/install/SYBASE.log" 2>/dev/null | sed 's/^/      /'
    echo "+ journalctl -u runshore-ase -n 10"; journalctl -u runshore-ase -n 10 --no-pager 2>/dev/null | sed 's/^/      /'
    fail "ASE did not start listening on $PORT within 180 s"
  fi
fi
echo "+ ss -ltn | grep :$PORT"; ss -ltnH "sport = :$PORT" | sed 's/^/      /'
grep -iE 'grace|license' "$SAP/ASE-16_1/install/SYBASE.log" 2>/dev/null | tail -2 | sed 's/^/    licence: /' || true

# isql as a login: password on stdin (first line), the SQL after it. Usage: sq LOGIN PASS [db] < sql
sq() { local who="$1" pw="$2" db="${3:-master}"
  { printf '%s\n' "$pw"; cat; } | runuser -u sybase -- env LANG=C LC_ALL=C bash -c ". $SAP/SYBASE.sh >/dev/null 2>&1; exec $ISQL -U$who -SSYBASE -D$db -w2000 -b" 2>&1 | grep -v '^Password:'; }
asa() { sq sa "$SAPW" "${1:-master}"; }

step "4. Log in as sa"
echo "+ isql -Usa -SSYBASE   (password on stdin)"
V="$(printf 'select @@version\ngo\n' | asa)"
printf '%s' "$V" | grep -q 'Adaptive Server Enterprise' || { printf '%s\n' "$V" | head -5 | sed 's/^/    /'; fail "sa could not log in (above)"; }
printf '%s\n' "$V" | grep -m1 'Adaptive Server' | sed 's/^ */    /' | cut -c1-120

step "5. Monitoring switched on (as version 1's New Relic registration does)"
printf '%s\n' 'sp_configure "enable monitoring", 1' go 'sp_configure "statement statistics active", 1' go \
  'sp_configure "per object statistics active", 1' go 'sp_configure "wait event timing", 1' go \
  'sp_configure "object lockwait timing", 1' go 'sp_configure "execution time monitoring", 1' go \
  'sp_configure "enable stmt cache monitoring", 1' go 'sp_configure "statement cache size", 100' go \
  | asa | grep -iE 'error|msg [0-9]+, level 1[6-9]' | sed 's/^/    /' || true
printf 'select name, value from master..sysconfigures where name in ("enable monitoring","statement statistics active","wait event timing")\ngo\n' | asa | grep -E 'enable monitoring|statement statistics|wait event' | sed 's/^ */    /'

step "6. Database runshore_app (version 1's devices and sizes)"
cat <<'SQL' | asa | grep -E 'DEV_|Msg' | sed 's/^/    /'
if not exists (select 1 from master..sysdevices where name = 'runshore_app_data_dev')
begin
  disk init name = 'runshore_app_data_dev', physname = '/opt/sap/data/runshore_app_data.dat', size = '500M'
  print 'DEV_CREATED runshore_app_data_dev'
end
else print 'DEV_PRESENT runshore_app_data_dev'
go
if not exists (select 1 from master..sysdevices where name = 'runshore_app_log_dev')
begin
  disk init name = 'runshore_app_log_dev', physname = '/opt/sap/data/runshore_app_log.dat', size = '200M'
  print 'DEV_CREATED runshore_app_log_dev'
end
else print 'DEV_PRESENT runshore_app_log_dev'
go
SQL
if printf 'if exists (select 1 from master..sysdatabases where name = "runshore_app") print "APPDB=1" else print "APPDB=0"\ngo\n' | asa | grep -q 'APPDB=1'; then
  echo "    runshore_app already exists"
else
  [ -f "$SQLD/create_app_database.sql" ] || fail "$SQLD/create_app_database.sql missing"
  echo "+ isql < apps/sybase-java/sql/create_app_database.sql"
  asa < "$SQLD/create_app_database.sql" | grep -E 'RUNSHORE_APP_CREATE|Msg|CREATE DATABASE' | sed 's/^/    /'
  printf 'if exists (select 1 from master..sysdatabases where name = "runshore_app") print "APPDB=1"\ngo\n' | asa | grep -q 'APPDB=1' || fail "runshore_app was not created"
fi

step "7. Logins (passwords made here, kept only in $CUST/sybase-*.env, 0600)"
login() {   # name file default_db role
  local n="$1" f="$CUST/$2" db="$3" role="${4:-}" pw="" fresh=0
  [ -f "$f" ] && pw="$(sed -n 's/^PASSWORD=//p' "$f")"
  [ -n "$pw" ] || { pw="$(newpw)"; fresh=1; }
  if printf 'if exists (select 1 from master..syslogins where name = "%s") print "LOGIN=1" else print "LOGIN=0"\ngo\n' "$n" | asa | grep -q 'LOGIN=1'; then
    if [ "$fresh" = 1 ]; then printf 'exec sp_password "%s", "%s", "%s"\ngo\n' "$SAPW" "$pw" "$n" | asa | grep -i 'msg' | sed 's/^/    /'; echo "    $n: existed; new password set"
    else echo "    $n: exists (password from $(basename "$f"))"; fi
  else
    printf 'exec sp_addlogin "%s", "%s", "%s"\ngo\n' "$n" "$pw" "$db" | asa | grep -i 'msg' | sed 's/^/    /'; echo "    $n: created (default database $db)"
  fi
  [ -n "$role" ] && printf 'if not exists (select 1 from master..sysloginroles lr, master..syssrvroles r, master..syslogins l where lr.srid = r.srid and lr.suid = l.suid and l.name = "%s" and r.name = "%s") exec sp_role "grant", %s, %s\ngo\n' "$n" "$role" "$role" "$n" | asa | grep -i 'msg' | sed 's/^/    /'
  ( umask 077; printf 'LOGIN=%s\nPASSWORD=%s\nSERVER=SYBASE\nPORT=5000\nDATABASE=%s\n' "$n" "$pw" "$db" > "$f" ); chown "$U" "$f"
}
login runshore_app      sybase-app.env      runshore_app oper_role
login runshore_workload sybase-workload.env runshore_app
login runshore_monitor  sybase-monitor.env  master  mon_role

step "8. Schema, grants and seed data (version 1's apps/sybase-java/sql)"
for f in grant_app_login.sql schema.sql verify_schema.sql grant_app_login.sql grant_workload_login.sql seed.sql verify_seed.sql; do [ -f "$SQLD/$f" ] || fail "$SQLD/$f missing"; done
run() { echo "+ isql -D runshore_app < $1"; asa runshore_app < "$SQLD/$1" > "/tmp/rs-ase-$1.out"; grep -E 'Msg [0-9]+, Level (1[6-9]|2[0-9])' "/tmp/rs-ase-$1.out" | head -3 | sed 's/^/    /' || true; }
run grant_app_login.sql
run schema.sql
run verify_schema.sql;  grep -q VERIFY_SCHEMA_ALL_CHECKS_OK /tmp/rs-ase-verify_schema.sql.out && echo "    schema checks: all OK" || { grep 'CHECK FAIL' /tmp/rs-ase-verify_schema.sql.out | sed 's/^/    /'; fail "schema checks failed"; }
run grant_app_login.sql
run grant_workload_login.sql
run seed.sql
run verify_seed.sql;    grep -q VERIFY_SEED_ALL_CHECKS_OK /tmp/rs-ase-verify_seed.sql.out && echo "    seed checks: all OK" || { grep 'CHECK FAIL' /tmp/rs-ase-verify_seed.sql.out | sed 's/^/    /'; fail "seed checks failed"; }
rm -f /tmp/rs-ase-*.out

step "9. Check each login can do what it should, and no more"
MPW="$(sed -n 's/^PASSWORD=//p' "$CUST/sybase-monitor.env")"; APW="$(sed -n 's/^PASSWORD=//p' "$CUST/sybase-app.env")"
R="$(printf 'select "ROLES=" + show_role()\ngo\n' | sq runshore_monitor "$MPW")"
ROLES="$(printf '%s' "$R" | sed -n 's/.*ROLES=//p' | head -1 | tr -s ' ')"
echo "    runshore_monitor roles: ${ROLES:-none}"
printf '%s' "$ROLES" | grep -q mon_role || fail "runshore_monitor has no mon_role"
printf '%s' "$ROLES" | grep -qE 'sa_role|sso_role' && fail "runshore_monitor has sa_role or sso_role"
# Verify the app login can activate the operational role used for ASE dump operations.
# The backup connection must issue SET ROLE oper_role ON in its own session as well.
AR="$(printf 'set role oper_role on\ngo\nselect "ROLES=" + show_role()\ngo\n' | sq runshore_app "$APW" runshore_app)"
APP_ROLES="$(printf '%s' "$AR" | sed -n 's/.*ROLES=//p' | head -1 | tr -s ' ')"
echo "    runshore_app active roles: ${APP_ROLES:-none}"
printf '%s' "$APP_ROLES" | grep -q oper_role || fail "runshore_app cannot activate oper_role"
N="$(printf 'select "ORDERS=" + convert(varchar(12), count(*)) from customer_orders\ngo\n' | sq runshore_app "$APW" runshore_app | sed -n 's/.*ORDERS=//p' | head -1 | tr -d ' ')"
echo "    runshore_app reads customer_orders: ${N:-?} rows"
[ -n "$N" ] || fail "runshore_app could not read customer_orders"
W="$(printf 'begin tran\ninsert customer_orders (customer_id) values (1)\nrollback tran\ngo\n' | sq runshore_app "$APW" runshore_app)"   # rolled back: nothing kept even if allowed
printf '%s' "$W" | grep -qi 'permission denied' && echo "    runshore_app cannot insert (SELECT only, as intended)" || echo "    NOTE runshore_app insert was not refused as expected: check grants"
unset MPW APW SAPW
echo "DONE"
RS_EOF_BODY

# ======================================================================== Mac
step "0. Where this runs"
L="$REPO/local/machines.env"; [ -f "$L" ] && . "$L"
WUSER="${RS_WIN_USER:-}"; LAN_IP="${RS_LAN_IP:-}"
[ -n "$WUSER" ] && [[ "$LAN_IP" =~ ^[0-9.]+$ ]] || { echo "RS_WIN_USER and RS_LAN_IP must be set in local/machines.env. Nothing changed."; exit 1; }
echo "Mac $(hostname -s) -> laptop $LAPTOP ($LAN_IP), WSL $DISTRO user $WUSER"
echo "+ ssh -o ConnectTimeout=8 $LAPTOP echo ok"
ssh -o ConnectTimeout=8 "$LAPTOP" echo ok >/dev/null 2>&1 || { echo "The laptop is not reachable (asleep or offline?). Nothing changed."; exit 1; }
echo "  reachable"
[ -f "$IMAGE" ] || { echo "Version 1's ASE image is not here: ${IMAGE#$REPO/}. Nothing changed."; exit 1; }
[ -f "$RESPONSE" ] || { echo "${RESPONSE#$REPO/} is missing (it holds the sa password). Nothing changed."; exit 1; }
SAPW="$(sed -n 's/^SY_CFG_ASE_PASSWORD=//p' "$RESPONSE" | tail -1)"; [ -n "$SAPW" ] || { echo "SY_CFG_ASE_PASSWORD not found in the response file. Nothing changed."; exit 1; }
echo "  image: ${IMAGE#$REPO/}; sa password: from ${RESPONSE#$REPO/} (not shown)"
wsl() { ssh -o ConnectTimeout=10 "$LAPTOP" wsl.exe -d "$DISTRO" --user "$WUSER" --exec "$@" 2>&1 | clean; }

step "1. Plan"
echo "  Mac -> laptop: ASE layer (2.1 GB) to ~/.runshore-customer/ase-layer.tar, unless already there"
echo "  Laptop (root): /opt/sap, user sybase, libaio link, service runshore-ase on port $PORT,"
echo "                 monitoring on, database runshore_app, logins runshore_app / runshore_workload /"
echo "                 runshore_monitor (mon_role); runshore_app has oper_role for ASE dump operations"
echo "  Windows:       port forward $PORT + firewall rule (asks separately)"
echo "  Licence: the image runs ASE in SAP's grace period (no licence key) -- fine for testing."
ask "Go ahead?" || { echo "Nothing changed."; exit 0; }

step "2. ASE layer to the laptop"
DEST="/home/$WUSER/.runshore-customer/ase-layer.tar"
echo "+ (laptop) sha256sum $DEST"
HAVE="$(wsl /usr/bin/sha256sum "$DEST" | awk '{print $1}' | head -1 || true)"   # missing file = not there yet, not an error
if [ "$HAVE" = "$LAYER_SHA" ]; then echo "  already there and intact"
else
  SIZE="$(python3 -c 'import sys,tarfile; print(tarfile.open(sys.argv[1]).getmember(sys.argv[2]).size)' "$IMAGE" "blobs/sha256/$LAYER_SHA" 2>/dev/null || true)"
  [[ "$SIZE" =~ ^[0-9]+$ ]] || { echo "Could not read the layer size from the image. Nothing changed."; exit 1; }
  # runshore-ase-scp: Windows' own ssh file copy (scp), then a copy inside WSL from C:. (Streaming 2 GB
  # through wsl.exe's input ran at ~6 MB a minute.)
  FREE_KB="$(df -Pk "$WORK" | awk 'NR==2 {print $4}')"
  [ "${FREE_KB:-0}" -gt $((SIZE / 1024 + 524288)) ] || { echo "This Mac needs $((SIZE / 1048576 + 512)) MB free in ${WORK%/*} for the copy (has $((${FREE_KB:-0} / 1024)) MB). Nothing changed."; exit 1; }
  echo "+ tar -xOf ${IMAGE#$REPO/} blobs/sha256/$LAYER_SHA > <Mac temp file>   ($((SIZE / 1048576)) MB, about 20 s)"
  tar -xOf "$IMAGE" "blobs/sha256/$LAYER_SHA" > "$WORK/ase-layer.tar"
  [ "$(wc -c < "$WORK/ase-layer.tar" | tr -d ' ')" = "$SIZE" ] || { echo "The layer did not unpack completely on this Mac. Nothing changed."; exit 1; }
  echo "+ ssh $LAPTOP cmd /c echo %USERPROFILE%"
  WINHOME="$(ssh -o ConnectTimeout=10 "$LAPTOP" cmd /c echo %USERPROFILE% 2>&1 | clean | tr -d '\r"' | grep -E '^[A-Za-z]:\\' | tail -1 || true)"   # Windows echo can add a stray quote
  [ -n "$WINHOME" ] || { echo "Could not read the Windows home folder on the laptop. Nothing changed."; exit 1; }
  echo "  Windows home: $WINHOME"
  echo "+ scp <Mac temp file> $LAPTOP:runshore-ase-layer.tar   (scp shows speed and progress)"
  # straight to the screen (/dev/tty): scp shows its progress bar only there, not in the log
  scp -o ConnectTimeout=10 "$WORK/ase-layer.tar" "$LAPTOP:runshore-ase-layer.tar" > /dev/tty 2>&1 < /dev/null || { echo "The copy to Windows failed (above). Run this again. Nothing else changed."; exit 1; }
  rm -f "$WORK/ase-layer.tar"
  WINFILE="$(wsl /usr/bin/wslpath -u "$WINHOME\\runshore-ase-layer.tar" | tail -1 || true)"
  echo "+ (laptop WSL) mkdir -p ~/.runshore-customer && cp $WINFILE $DEST && rm $WINFILE"
  wsl /usr/bin/mkdir -p "/home/$WUSER/.runshore-customer" >/dev/null || true
  wsl /bin/cp "$WINFILE" "$DEST" || true
  HAVE="$(wsl /usr/bin/sha256sum "$DEST" | awk '{print $1}' | head -1 || true)"   # missing file = not there yet, not an error
  wsl /bin/rm -f "$WINFILE" >/dev/null || true
  [ "$HAVE" = "$LAYER_SHA" ] || { echo "  The layer did not arrive intact (sha256 ${HAVE:-none}). Run this again. Nothing else changed."; exit 1; }
  echo "  arrived intact (sha256 matches the layer's name)"
fi

step "3. Laptop: ASE (as root)"
IFS= read -r -s -p "WSL sudo password for $WUSER on the laptop (not shown, not saved; just Enter if sudo needs none): " SUDOPW < /dev/tty; echo
SUM="$(printf '%s' "$(cat "$WORK/body.sh")" | sha256_stdin)"
[[ "$SUM" =~ ^[0-9a-f]{64}$ ]] || { echo "Could not compute the script checksum. Nothing changed."; exit 1; }
WB64="$(base64 < "$WORK/wrap.sh" | tr -d '\n')"
SPH="$(printf '%s' "$SUDOPW" | sha256_stdin)"
echo "+ ssh $LAPTOP wsl.exe -d $DISTRO --user $WUSER --exec /bin/bash -lc \"bash <(echo <wrapper, base64> | base64 -d) <body sha256>\"   (passwords and the body on stdin)"
: > "$WORK/laptop.out"
{ printf '%s\n%s\n%s\n' "$SUDOPW" "$SAPW" "$SPH"; cat "$WORK/body.sh"; } \
  | ssh -o ConnectTimeout=10 "$LAPTOP" wsl.exe -d "$DISTRO" --user "$WUSER" --exec /bin/bash -lc "\"bash <(echo $WB64 | base64 -d) $SUM\"" 2>&1 \
  | clean | while IFS= read -r line; do printf '%s\n' "$line" >> "$WORK/laptop.out"; printf '    %s\n' "$line"; done
SUDOPW=""; SAPW=""
grep -q '^STDIN_OK' "$WORK/laptop.out" || { echo "The laptop did not receive the script intact (see above). Nothing changed there."; exit 1; }
grep -q '^SUDO=refused' "$WORK/laptop.out" && { echo "sudo refused the password. Nothing changed."; exit 1; }
if grep -q '^FAIL' "$WORK/laptop.out" || ! grep -q '^DONE' "$WORK/laptop.out"; then echo; echo "RESULT: a laptop step failed (see above). Send me this output."; exit 1; fi

step "4. Windows: port forward $PORT and firewall rule (existing expose script; it asks once)"
echo "+ bash tools/environments/runshore-customer-site-expose.sh setup --engine none --port $PORT"
( export RS_WIN_USER RS_LAN_IP; bash "$REPO/tools/environments/runshore-customer-site-expose.sh" setup --engine none --port "$PORT" ) || true

step "5. From this Mac: is ASE reachable on $LAN_IP:$PORT?"
echo "+ nc -z -w 5 $LAN_IP $PORT"
if nc -z -w 5 "$LAN_IP" "$PORT" 2>/dev/null; then echo "  yes"; else echo "  not yet (the port forward may need a moment, or was not set up)"; fi

echo
echo "RESULT: SAP ASE runs on the laptop as service runshore-ase, port $PORT, with database runshore_app"
echo "  (version 1's Customer Orders schema and seed data) and logins runshore_app (oper_role), runshore_workload,"
echo "  runshore_monitor (mon_role). Passwords: ~/.runshore-customer/sybase-*.env on the laptop."
echo "Next: TLS for ASE, the Spring Boot app, then RunShore's Sybase adapter (New Relic + Splunk). Send me this output."
