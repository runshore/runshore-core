#!/usr/bin/env bash
# =============================================================================
# runshore-customer-mongodb-wsl.sh
# RUN ON: Mac (any Terminal). Reaches the Windows laptop itself (ssh runshore-laptop,
#   WSL RunShore-Ubuntu-24.04). Asks for your WSL sudo password once (not shown, not saved).
#
# A MongoDB "customer site" on the laptop, the stand-in for a customer's MongoDB,
# then added to RunShore as customer database "shop-mongodb" and tested.
#   Laptop (WSL), only after you agree:
#     1. MongoDB 8.0 from MongoDB's official repository (if not installed)
#     2. a self-signed TLS certificate (/etc/mongod-runshore/server.pem)
#     3. /etc/mongod.conf: all addresses, TLS required, login required, profiler
#        slowOp (original kept as /etc/mongod.conf.bak-runshore)
#     4. administrator runshore_admin (password only in ~/.runshore-customer/
#        mongodb-admin.env on the laptop, 0600) + Percona's monitoring role
#        pmmMonitor and account runshore_monitor (random password made here,
#        never shown) + 500 sample orders in shop.orders
#   Windows: port forward 27017 and firewall rule, by the existing
#     tools/environments/runshore-customer-site-expose.sh (--engine none)
#   RunShore (Mac backend): add or update shop-mongodb, Test; Register if you agree.
# Passwords travel on stdin only. The laptop checks the script's checksum before
# running it. Idempotent: a working shop-mongodb only gets its Test run again.
# Nothing committed. Output logged and copied to the clipboard.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
API="http://127.0.0.1:8080/api/v1/observe/customer-databases"
NAME=shop-mongodb; CUSTOMER=shop; PORT=27017
LAPTOP=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/environments/customer-mongodb-wsl-$TS.log"; mkdir -p "$(dirname "$LOG")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs-cmongo.XXXXXX")"
SUDOPW=""; PW=""
exec > >(tee "$LOG") 2>&1
step() { echo; echo "=== $* ==="; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a; [ "$a" = "y" ]; }
finish() { SUDOPW=""; PW=""; rm -rf "$WORK"; echo; echo "Log: $LOG"; if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi; }
trap finish EXIT
show_api() { python3 -c '
import json,sys
raw=sys.stdin.read()
try: d=json.loads(raw)
except Exception: print("  (not JSON) " + raw[:300]); sys.exit(0)
for c in d.get("checks") or []: print("  %-5s %s" % (c.get("status",""), c.get("text","")))
for k in ("message","error"):
    if d.get(k): print("  " + k + ": " + str(d[k]))
'; }
rs_state() { curl -sS -m 10 "$API" | python3 -c '
import json,sys
d=json.load(sys.stdin); n=sys.argv[1]
for x in (d.get("databases") if isinstance(d,dict) else d) or []:
    if x.get("name")==n: print("yes", "registered" if x.get("registered") else "unregistered"); break
else: print("no -")' "$NAME"; }
rs_test() { echo "+ curl -X POST $API/$NAME/test"; curl -sS -m 180 -X POST "$API/$NAME/test" -H 'Content-Type: application/json' > "$WORK/test.json" || true; show_api < "$WORK/test.json"; ! grep -q '"FAIL"' "$WORK/test.json" && grep -q '"PASS"' "$WORK/test.json"; }
cat > "$WORK/wrap.sh" <<'RS_EOF_WRAP'
# runshore laptop wrapper (WSL, runs as the WSL user). stdin: line 1 sudo password, line 2 monitor password,
# then the body script. $1 = sha256 of the body (checked before anything runs), $2 = the laptop's LAN address.
set -u
IFS= read -r S || S=""; S="${S%$'\r'}"
IFS= read -r M || M=""; M="${M%$'\r'}"
IFS= read -r H || H=""; H="${H%$'\r'}"
BODY="$(cat)"
if [ -n "$S" ]; then
  if [ "$(printf '%s' "$S" | sha256sum | cut -c1-64)" = "$H" ]; then echo "PASSWORD_INTACT yes (what you typed on the Mac arrived unchanged)"
  else echo "PASSWORD_INTACT no (the typed password was changed on the way: a non-ASCII character such as a pound sign?)"; fi
fi
GOT="$(printf '%s' "$BODY" | sha256sum | cut -c1-64)"
if [ "$GOT" != "${1:-}" ]; then unset S M; echo "STDIN_BAD the script did not arrive intact over ssh/wsl.exe (got ${#BODY} bytes). Nothing changed."; exit 0; fi
echo "STDIN_OK ${#BODY} bytes, checksum matches"
if sudo -n true 2>/dev/null; then
  unset S; echo "SUDO=nopass"; printf '%s\n' "$M" | sudo -n env RS_LAN_IP_IN="${2:-}" bash -c "$BODY"
elif [ -n "$S" ] && SERR="$(printf '%s\n' "$S" | sudo -S -p '' -k -v 2>&1 >/dev/null)"; then
  echo "SUDO=ok"; { printf '%s\n' "$S"; printf '%s\n' "$M"; } | sudo -S -p '' -k env RS_LAN_IP_IN="${2:-}" bash -c "$BODY"
else
  [ -n "$S" ] || SERR="no password was typed"
  echo "SUDO=refused: $(printf '%s' "${SERR:-}" | tr '\n' ' ' | cut -c1-200) -- Nothing changed."
fi
unset S M
RS_EOF_WRAP
cat > "$WORK/body.sh" <<'RS_EOF_BODY'
# ---- runs INSIDE WSL as root (one sudo call). stdin: line 1 = new password for runshore_monitor ----
set -u
IFS= read -r MPW || MPW=""; MPW="${MPW%$'\r'}"
[[ "$MPW" =~ ^[A-Za-z0-9]{20,64}$ ]] || { echo "FAIL the monitor password did not arrive"; exit 0; }
x() { echo "+ $*"; "$@"; }
step() { echo; echo "--- $*"; }
U="${SUDO_USER:-root}"; UHOME="$(getent passwd "$U" | cut -d: -f6)"; [ -n "$UHOME" ] || UHOME=/root
LAN_IP="${RS_LAN_IP_IN:-}"
CERTD=/etc/mongod-runshore; CONF=/etc/mongod.conf; ADMINF="$UHOME/.runshore-customer/mongodb-admin.env"
MS() { mongosh --nodb --norc --quiet "$@"; }

step "1. MongoDB 8.0 installed? (official MongoDB repository for Ubuntu 24.04)"
if command -v mongod >/dev/null 2>&1; then echo "  [OK] already installed: $(mongod --version | head -1)"
else
  export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a   # never wait for a question nobody can answer
  x apt-get -o DPkg::Lock::Timeout=120 install -y -q gnupg curl >/dev/null
  echo "+ curl -fsSL https://www.mongodb.org/static/pgp/server-8.0.asc | gpg --dearmor -o /usr/share/keyrings/mongodb-server-8.0.gpg"
  curl -fsSL https://www.mongodb.org/static/pgp/server-8.0.asc | gpg --batch --yes --dearmor -o /usr/share/keyrings/mongodb-server-8.0.gpg || { echo "FAIL could not fetch MongoDB's signing key"; exit 0; }
  echo "+ write /etc/apt/sources.list.d/mongodb-org-8.0.list"
  echo "deb [ arch=amd64,arm64 signed-by=/usr/share/keyrings/mongodb-server-8.0.gpg ] https://repo.mongodb.org/apt/ubuntu noble/mongodb-org/8.0 multiverse" > /etc/apt/sources.list.d/mongodb-org-8.0.list
  x apt-get -o DPkg::Lock::Timeout=120 update -q >/dev/null
  x apt-get -o DPkg::Lock::Timeout=120 install -y -q mongodb-org >/dev/null || { echo "FAIL apt-get install mongodb-org (another apt still running? it waited 2 minutes for the lock)"; exit 0; }
  echo "  [OK] installed: $(mongod --version | head -1)"
fi

step "2. TLS certificate (self-signed, for this test site only)"
mkdir -p "$CERTD"
if [ -s "$CERTD/server.pem" ]; then echo "  [OK] $CERTD/server.pem exists"
else
  SAN="IP:127.0.0.1,DNS:localhost${LAN_IP:+,IP:$LAN_IP}"
  x openssl req -x509 -newkey rsa:2048 -nodes -days 825 -subj "/CN=runshore-customer-mongodb" -addext "subjectAltName=$SAN" -keyout "$CERTD/key.pem" -out "$CERTD/crt.pem" 2>/dev/null
  cat "$CERTD/crt.pem" "$CERTD/key.pem" > "$CERTD/server.pem"; rm -f "$CERTD/key.pem"
  echo "  [OK] created $CERTD/server.pem (subjectAltName $SAN)"
fi
chown -R mongodb:mongodb "$CERTD"; chmod 700 "$CERTD"; chmod 600 "$CERTD/server.pem"

step "3. mongod.conf: all addresses, TLS required, login required, profiler slowOp"
# MongoDB 8.0 will not start TLS without a chain of trust (SERVER-72839): CAFile is the self-signed
# certificate itself. With a CAFile, clients would have to show a certificate; RunShore and PMM log in
# with a password over TLS, so allowConnectionsWithoutCertificates is on.
[ -s "$CERTD/crt.pem" ] || { echo "FAIL $CERTD/crt.pem is missing (remove $CERTD/server.pem and run again to make a new pair)"; exit 0; }
WANT="$(cat <<'CONF_EOF'
# RunShore customer test site (written by tools/environments/runshore-customer-mongodb-wsl.sh)
storage:
  dbPath: /var/lib/mongodb
systemLog:
  destination: file
  logAppend: true
  path: /var/log/mongodb/mongod.log
net:
  port: 27017
  bindIp: 0.0.0.0
  tls:
    mode: requireTLS
    certificateKeyFile: /etc/mongod-runshore/server.pem
    CAFile: /etc/mongod-runshore/crt.pem
    allowConnectionsWithoutCertificates: true
processManagement:
  timeZoneInfo: /usr/share/zoneinfo
security:
  authorization: enabled
operationProfiling:
  mode: slowOp
  slowOpThresholdMs: 100
CONF_EOF
)"
CHANGED=0
if [ -f "$CONF" ] && [ "$(cat "$CONF")" = "$WANT" ]; then echo "  [OK] $CONF already as wanted"
else
  [ -f "$CONF" ] && [ ! -f "$CONF.bak-runshore" ] && x cp -p "$CONF" "$CONF.bak-runshore"
  printf '%s\n' "$WANT" > "$CONF"; CHANGED=1; echo "  [OK] $CONF written (original kept as $CONF.bak-runshore)"
fi

step "4. mongod running"
x systemctl enable mongod >/dev/null 2>&1
if [ "$CHANGED" = 1 ] || ! systemctl is-active --quiet mongod; then x systemctl restart mongod; fi
for _ in $(seq 1 40); do MS --eval 'try{const d=connect("mongodb://127.0.0.1:27017/admin?tls=true&tlsAllowInvalidCertificates=true&serverSelectionTimeoutMS=2000");print(d.runCommand({ping:1}).ok)}catch(e){print(0)}' 2>/dev/null | grep -qx 1 && break; sleep 1; done
MS --eval 'try{const d=connect("mongodb://127.0.0.1:27017/admin?tls=true&tlsAllowInvalidCertificates=true&serverSelectionTimeoutMS=3000");print("PING "+d.runCommand({ping:1}).ok)}catch(e){print("PING 0 "+e.message)}' | sed 's/^/  /'
systemctl is-active --quiet mongod && echo "  [OK] mongod is running (TLS required)" || { echo "FAIL mongod is not running. Its own reason:"; journalctl -u mongod -n 5 --no-pager 2>/dev/null | grep -oE '"errmsg":"[^"]*"' | tail -1 | sed 's/^/  /'; exit 0; }

step "5. administrator (first account, created through MongoDB's localhost exception)"
mkdir -p "$(dirname "$ADMINF")"; chown "$U" "$(dirname "$ADMINF")"; chmod 700 "$(dirname "$ADMINF")"
APW="$(sed -n 's/^MONGO_ADMIN_PASSWORD=//p' "$ADMINF" 2>/dev/null | tail -1)"
if [ -z "$APW" ]; then
  APW="$(tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 32)"
  R="$(MONGO_ADMIN_PW="$APW" MS --eval 'try{const d=connect("mongodb://127.0.0.1:27017/admin?tls=true&tlsAllowInvalidCertificates=true");d.createUser({user:"runshore_admin",pwd:process.env.MONGO_ADMIN_PW,roles:["root"]});print("CREATED")}catch(e){print("ERR "+e.message)}')"
  case "$R" in CREATED) ( umask 077; printf 'MONGO_ADMIN_USER=runshore_admin\nMONGO_ADMIN_PASSWORD=%s\n' "$APW" > "$ADMINF" ); chown "$U" "$ADMINF"; echo "  [OK] runshore_admin created; password kept in $ADMINF (0600, not shown)";;
    *) echo "FAIL could not create the administrator ($R). If accounts already exist, put their administrator in $ADMINF as MONGO_ADMIN_PASSWORD=..."; exit 0;; esac
else echo "  [OK] using the administrator in $ADMINF (password not shown)"; fi

step "6. monitoring role and account (Percona's least privilege for PMM) + sample data"
R="$(MONGO_ADMIN_PW="$APW" MONGO_MON_PW="$MPW" MS --eval '
try {
  const d = connect("mongodb://runshore_admin:" + encodeURIComponent(process.env.MONGO_ADMIN_PW) + "@127.0.0.1:27017/admin?authSource=admin&tls=true&tlsAllowInvalidCertificates=true");
  const a = d.getSiblingDB("admin");
  const privs = [
    { resource: { db: "", collection: "" }, actions: ["dbHash", "find", "listIndexes", "listCollections", "collStats", "dbStats", "indexStats"] },
    { resource: { db: "", collection: "system.version" }, actions: ["find"] },
    { resource: { db: "", collection: "system.profile" }, actions: ["find", "dbStats", "collStats", "indexStats"] } ];
  if (a.getRole("pmmMonitor")) { a.updateRole("pmmMonitor", { privileges: privs, roles: [] }); print("ROLE updated pmmMonitor"); }
  else { a.createRole({ role: "pmmMonitor", privileges: privs, roles: [] }); print("ROLE created pmmMonitor"); }
  const major = parseInt(a.version().split(".")[0], 10);
  const roles = [ { db: "admin", role: "pmmMonitor" }, { db: "local", role: "read" }, { db: "admin", role: "clusterMonitor" } ];
  if (major >= 8) roles.push({ db: "admin", role: "directShardOperations" });
  if (a.getUser("runshore_monitor")) { a.updateUser("runshore_monitor", { pwd: process.env.MONGO_MON_PW, roles: roles }); print("USER updated runshore_monitor (new password, roles " + roles.map(r => r.role + "@" + r.db).join(",") + ")"); }
  else { a.createUser({ user: "runshore_monitor", pwd: process.env.MONGO_MON_PW, roles: roles }); print("USER created runshore_monitor (roles " + roles.map(r => r.role + "@" + r.db).join(",") + ")"); }
  const s = d.getSiblingDB("shop");
  if (s.orders.countDocuments() === 0) {
    const docs = []; for (let i = 1; i <= 500; i++) docs.push({ order_no: i, customer: "c" + (i % 37), status: ["pending","paid","shipped"][i % 3], total: Math.round(Math.random() * 50000) / 100, created: new Date() });
    s.orders.insertMany(docs); s.orders.createIndex({ customer: 1 }); print("DATA shop.orders: 500 sample orders");
  } else print("DATA shop.orders: " + s.orders.countDocuments() + " orders (kept)");
  print("VERSION " + a.version());
} catch (e) { print("ERR " + e.message); }')"
printf '%s\n' "$R" | sed 's/^/  /'
unset APW MPW
printf '%s' "$R" | grep -q '^ERR' && { echo "FAIL monitoring account step"; exit 0; }
echo "DONE"
RS_EOF_BODY

step "0. Where this runs"
L="$REPO/local/machines.env"; [ -f "$L" ] && . "$L"
WUSER="${RS_WIN_USER:-}"; LAN_IP="${RS_LAN_IP:-}"
[ -n "$WUSER" ] && [[ "$LAN_IP" =~ ^[0-9.]+$ ]] || { echo "RS_WIN_USER and RS_LAN_IP must be set in local/machines.env. Nothing changed."; exit 1; }
echo "Mac $(hostname -s) -> laptop $LAPTOP ($LAN_IP), WSL $DISTRO user $WUSER"
echo "+ ssh -o ConnectTimeout=8 $LAPTOP echo ok"
ssh -o ConnectTimeout=8 "$LAPTOP" echo ok >/dev/null 2>&1 || { echo "The laptop is not reachable (asleep or offline?). Nothing changed."; exit 1; }
# The backend is a compiled program (scripts/runtime/manage-stack.sh starts it WITHOUT rebuilding).
# If its Go code is newer than the program, the new code is not running: offer the rebuild first.
BIN="$REPO/ui/backend/database-assessment-platform"
NEWER="$(find "$REPO/ui/backend" -name '*.go' ! -name '*_test.go' -newer "$BIN" 2>/dev/null | head -3)"
echo "+ backend program: $(ls -l "$BIN" 2>/dev/null | awk '{print $6, $7, $8}')"
if [ ! -x "$BIN" ] || [ -n "$NEWER" ]; then
  echo "  The running backend is older than its code, so today's changes are not in it:"; printf '    %s\n' ${NEWER#"$REPO/"}
  if ask "Rebuild and restart RunShore now (bash scripts/runtime/manage-stack.sh full; RunShore's own processes only)?"; then
    echo "+ bash scripts/runtime/manage-stack.sh full"
    bash "$REPO/scripts/runtime/manage-stack.sh" full || { echo "The rebuild failed (above). Nothing else changed."; exit 1; }
    for _ in $(seq 1 60); do curl -s -m 2 -o /dev/null "$API" && break; sleep 2; done
  else echo "Not rebuilt: RunShore would refuse MongoDB. Nothing changed."; exit 1; fi
fi
echo "+ curl $API"
curl -s -m 5 -o /dev/null "$API" || { echo "The backend is not answering on :8080 (start it: bash scripts/runtime/manage-stack.sh). Nothing changed."; exit 1; }

step "1. Already working?"
read -r KNOWN STATE <<< "$(rs_state)"; echo "$NAME in RunShore: $KNOWN ($STATE)"
if [ "$KNOWN" = yes ] && rs_test; then echo; echo "RESULT: $NAME already set up and its Test passes. Nothing changed."; exit 0; fi
if [ "$KNOWN" = yes ] && [ "$STATE" = registered ]; then echo "$NAME is registered with PMM, so RunShore will not change its password: Unregister it (Manage), then run this again."; exit 1; fi

step "2. Plan"
echo "  laptop WSL: MongoDB 8.0 (install if missing), TLS certificate, mongod.conf (TLS + login + profiler),"
echo "              runshore_admin (first run only), role pmmMonitor, account runshore_monitor (new random password), 500 sample orders"
echo "  Windows:    port forward $PORT + firewall rule (tools/environments/runshore-customer-site-expose.sh --engine none)"
echo "  RunShore:   $( [ "$KNOWN" = yes ] && echo update || echo add ) $NAME (customer $CUSTOMER, MongoDB, $LAN_IP:$PORT, account runshore_monitor), then Test"
ask "Go ahead?" || { echo "Nothing changed."; exit 0; }

step "3. Laptop: MongoDB"
IFS= read -r -s -p "WSL sudo password for $WUSER on the laptop (not shown, not saved; just Enter if sudo needs none): " SUDOPW; echo
PW="$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 28 || true)"; [ "${#PW}" -eq 28 ] || { echo "Could not make a password."; exit 1; }
sha256_stdin() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -c1-64; else sha256sum | cut -c1-64; fi; }
SUM="$(printf '%s' "$(cat "$WORK/body.sh")" | sha256_stdin)"   # same bytes the laptop gets from "$(cat)"
[[ "$SUM" =~ ^[0-9a-f]{64}$ ]] || { echo "Could not compute the script checksum. Nothing changed."; exit 1; }
WB64="$(base64 < "$WORK/wrap.sh" | tr -d '\n')"
echo "+ ssh $LAPTOP wsl.exe -d $DISTRO --user $WUSER --exec /bin/bash -lc \"bash <(echo <wrapper, base64> | base64 -d) <body sha256> $LAN_IP\"   (passwords and the body on stdin)"
: > "$WORK/laptop.out"
SPH="$(printf '%s' "$SUDOPW" | sha256_stdin)"   # fingerprint only, on stdin; the laptop reports intact yes/no
case "$SUDOPW" in *[![:print:]]*|*[^[:ascii:]]*) echo "  note: the password has non-ASCII characters; they may not survive Windows ssh";; esac 2>/dev/null || true
{ printf '%s\n%s\n%s\n' "$SUDOPW" "$PW" "$SPH"; cat "$WORK/body.sh"; } \
  | ssh -o ConnectTimeout=10 "$LAPTOP" wsl.exe -d "$DISTRO" --user "$WUSER" --exec /bin/bash -lc "\"bash <(echo $WB64 | base64 -d) $SUM $LAN_IP\"" 2>&1 \
  | while IFS= read -r line; do line="${line%$'\r'}"; case "$line" in *post-quantum*|*"store now, decrypt later"*|*"may need to be upgraded"*|*openssh.com/pq*) ;; *) printf '%s\n' "$line" >> "$WORK/laptop.out"; printf '    %s\n' "$line";; esac; done
SUDOPW=""
grep -q '^STDIN_OK' "$WORK/laptop.out" || { echo "The laptop did not receive the script intact (see above). Nothing changed there."; exit 1; }
grep -q '^SUDO=refused' "$WORK/laptop.out" && { echo "sudo refused the password. Nothing changed."; exit 1; }
if grep -q '^FAIL' "$WORK/laptop.out" || ! grep -q '^DONE' "$WORK/laptop.out"; then echo "A laptop step failed (see above). RunShore was not changed."; exit 1; fi

step "4. Windows: port forward $PORT and firewall rule (existing expose script; it asks once)"
echo "+ bash tools/environments/runshore-customer-site-expose.sh setup --engine none --port $PORT"
# Run it straight on this Terminal (no filter): its "Go ahead?" question must be visible before you answer.
( export RS_WIN_USER RS_LAN_IP; bash "$REPO/tools/environments/runshore-customer-site-expose.sh" setup --engine none --port "$PORT" ) || true

step "5. RunShore: store $NAME with the new password"
if [ "$KNOWN" = yes ]; then
  BASE="$(printf '{"customer":"%s","location":"another","host":"%s","port":%s,"user":"runshore_monitor"}' "$CUSTOMER" "$LAN_IP" "$PORT")"; METHOD=PUT; URL="$API/$NAME"
else
  BASE="$(printf '{"customer":"%s","name":"%s","engine":"mongodb","direction":"pull","location":"another","host":"%s","port":%s,"user":"runshore_monitor","owner":"customer"}' "$CUSTOMER" "$NAME" "$LAN_IP" "$PORT")"; METHOD=POST; URL="$API"
fi
echo "+ curl -X $METHOD $URL  $BASE + password (on stdin, not shown)"
printf '%s' "$PW" | python3 -c 'import json,sys; d=json.loads(sys.argv[1]); d["password"]=sys.stdin.read(); sys.stdout.write(json.dumps(d))' "$BASE" \
  | curl -sS -m 30 -X "$METHOD" "$URL" -H 'Content-Type: application/json' --data-binary @- > "$WORK/save.json" || true
PW=""
show_api < "$WORK/save.json"
grep -q '"error"' "$WORK/save.json" && { echo "RunShore did not accept it (above). Has runshore-v2-cdb-mongodb-v1.sh been run?"; exit 1; }

step "6. Test connection ($NAME)"
if rs_test; then
  if ask "Register $NAME with PMM now?"; then
    echo "+ curl -X POST $API/$NAME/register"
    curl -sS -m 300 -X POST "$API/$NAME/register" -H 'Content-Type: application/json' | show_api || true
  fi
  echo; echo "RESULT: $NAME on the laptop, added to RunShore and tested. Send me this output."
else
  echo; echo "RESULT: $NAME stored; the Test reports a problem (above). Send me this output."
fi
