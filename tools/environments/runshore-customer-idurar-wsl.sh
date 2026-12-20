#!/usr/bin/env bash
# =============================================================================
# runshore-customer-idurar-wsl.sh
# RUN ON: Mac (any Terminal). Reaches the Windows laptop itself (ssh runshore-laptop,
#   WSL RunShore-Ubuntu-24.04, as your WSL user). No sudo, no password to type.
#
# The customer site's MongoDB app is IDURAR (as in DEMO). This makes the laptop's
# MongoDB the IDURAR customer database and runs IDURAR against it:
#   Laptop (WSL), only after you agree:
#     1. MongoDB (127.0.0.1:27017, TLS): database "idurar", user "idurar" (readWrite on idurar
#        only) -- the same user and role DEMO makes. Done as runshore_admin (password read from
#        ~/.runshore-customer/mongodb-admin.env on the laptop, never shown).
#     2. IDURAR backend/.env: DATABASE (TLS) and JWT_SECRET, mode 600 (backup first). The idurar
#        password is made once and kept only there.
#     3. npm install (backend, frontend) only if their packages do not load.
#     4. IDURAR's own setup (npm run setup: demo admin, settings) only if no admin exists yet.
#     5. Start the backend (:8888) and frontend (:3000) if not running. Logs: ~/.runshore-customer/logs
#   RunShore (Mac backend): add customer database "idurar-mongodb" (customer idurar, database idurar,
#     account runshore_monitor; its password is taken from RunShore's stored shop-mongodb entry and
#     sent on stdin, never shown), Test; Register if you agree.
#   Only if you agree separately: unregister and remove "shop-mongodb" from RunShore and drop the
#     made-up "shop" database (500 sample orders) on the laptop.
# Idempotent: a second run changes nothing that is already right. Nothing committed.
# Output logged under logs/environments/ and copied to the clipboard.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
API="http://127.0.0.1:8080/api/v1/observe/customer-databases"
NAME=idurar-mongodb; CUSTOMER=idurar; DBNAME=idurar; PORT=27017; OLD=shop-mongodb
LAPTOP=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/environments/customer-idurar-wsl-$TS.log"; mkdir -p "$(dirname "$LOG")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs-cidurar.XXXXXX")"
exec > >(tee "$LOG") 2>&1
step() { echo; echo "=== $* ==="; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
finish() { rm -rf "$WORK"; echo; echo "Log: ${LOG#$REPO/}"; if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi; }
trap finish EXIT
clean() { while IFS= read -r l; do l="${l%$'\r'}"; case "$l" in "** "*) ;; *) printf '%s\n' "$l";; esac; done; }
show_api() { python3 -c '
import json,sys
raw=sys.stdin.read()
try: d=json.loads(raw)
except Exception: print("  (not JSON) " + raw[:300]); sys.exit(0)
for c in d.get("checks") or []: print("  %-5s %s" % (c.get("status",""), c.get("text","")))
for k in ("message","error"):
    if d.get(k): print("  " + k + ": " + str(d[k]))
'; }
rs_state() { curl -sS -m 10 "$API" 2>/dev/null | python3 -c '
import json,sys
try: d=json.load(sys.stdin)
except Exception: print("down"); sys.exit(0)
n=sys.argv[1]
for x in (d.get("databases") if isinstance(d,dict) else d) or []:
    if x.get("name")==n: print("registered" if x.get("registered") else "unregistered"); break
else: print("absent")' "$1"; }

# ----------------------------------------------------------------- laptop body (WSL user)
IFS= read -r -d '' BODY <<'RS_BODY' || true
set -u
DROP_SHOP="${1:-0}"
APP="$HOME/runshore-v2/apps/idurar/application"; B="$APP/backend"; F="$APP/frontend"
CUST="$HOME/.runshore-customer"; ADMINF="$CUST/mongodb-admin.env"; LG="$CUST/logs"; BK="$CUST/backups"
API_PORT=8888; WEB_PORT=3000
mkdir -p "$LG" "$BK"; chmod 700 "$CUST"
up() { ss -ltnH "sport = :$1" 2>/dev/null | grep -q .; }
mask() { sed -E 's#(mongodb(\+srv)?://)[^@/ ]*@#\1****@#g'; }
stop() { echo "RESULT=FAIL $*"; exit 0; }
wait_port() {   # port seconds label -> waits, a progress line every 10 s
  local port="$1" max="$2" label="$3" t=0
  while [ "$t" -lt "$max" ]; do
    up "$port" && return 0
    sleep 2; t=$((t + 2))
    [ $((t % 10)) -eq 0 ] && echo "    ... $label not listening on $port yet (${t}s of ${max}s)"
  done
  up "$port"
}
why() {   # port log pattern -> what is known when a start failed
  echo "    log ($2):"; if [ -s "$2" ]; then tail -12 "$2" | mask | sed 's/^/      /'; else echo "      (log empty)"; fi
  echo "+ pgrep -af '$3'"; pgrep -af "$3" | sed 's/^/      /' || echo "      (no such process)"
  echo "+ ss -ltnp | grep :$1"; ss -ltnpH "sport = :$1" 2>/dev/null | sed 's/^/      /' || true
}

echo "[1/6] Checks"
echo "+ systemctl is-active mongod"; s="$(systemctl is-active mongod 2>/dev/null)"; echo "    $s"; [ "$s" = active ] || stop "MongoDB is not running on the laptop"
[ -f "$ADMINF" ] || stop "$ADMINF missing (run runshore-customer-mongodb-wsl.sh first)"
[ -f "$B/package.json" ] && [ -f "$F/package.json" ] || stop "IDURAR source not found in $APP"
command -v node >/dev/null && command -v mongosh >/dev/null || stop "node or mongosh missing"
echo "    mongod active, admin file present, IDURAR source present, node $(node --version)"

echo "[2/6] MongoDB: database idurar, user idurar (readWrite on idurar only)"
IPW="$(sed -nE 's#^[[:space:]]*DATABASE[[:space:]]*=[[:space:]]*"?mongodb://idurar:([A-Za-z0-9]+)@127\.0\.0\.1:27017/.*#\1#p' "$B/.env" 2>/dev/null | tail -1)"
if [ -n "$IPW" ]; then echo "    reusing the idurar password already in backend/.env"
else IPW="$(python3 -c 'import secrets,string; print("".join(secrets.choice(string.ascii_letters+string.digits) for _ in range(32)))')"; echo "    new 32-character password made (kept only in backend/.env)"; fi
MA_U="$(sed -n 's/^MONGO_ADMIN_USER=//p' "$ADMINF" | tail -1)"; MA_P="$(sed -n 's/^MONGO_ADMIN_PASSWORD=//p' "$ADMINF" | tail -1)"
[ -n "$MA_U" ] && [ -n "$MA_P" ] || stop "admin login missing from $ADMINF"
echo "+ mongosh --nodb --norc --quiet --eval <script>   (as $MA_U over TLS; passwords from environment, not shown)"
R="$(MA_U="$MA_U" MA_P="$MA_P" IPW="$IPW" DROP_SHOP="$DROP_SHOP" mongosh --nodb --norc --quiet --eval '
const e = process.env;
const m = new Mongo("mongodb://" + encodeURIComponent(e.MA_U) + ":" + encodeURIComponent(e.MA_P) +
  "@127.0.0.1:27017/admin?authSource=admin&tls=true&tlsAllowInvalidCertificates=true&directConnection=true");
const d = m.getDB("idurar");
const roles = [{ role: "readWrite", db: "idurar" }];
if (d.getUser("idurar")) { d.updateUser("idurar", { pwd: e.IPW, roles: roles }); print("USER updated"); }
else { d.createUser({ user: "idurar", pwd: e.IPW, roles: roles }); print("USER created"); }
const u = d.getUser("idurar");
print("ROLES " + u.roles.map(r => r.role + "@" + r.db).join(","));
const names = m.getDB("admin").adminCommand({ listDatabases: 1, nameOnly: true }).databases.map(x => x.name);
if (e.DROP_SHOP === "1" && names.includes("shop")) { m.getDB("shop").dropDatabase(); print("SHOP dropped"); }
else if (names.includes("shop")) print("SHOP kept");
else print("SHOP absent");
' 2>&1)"; rc=$?
printf '%s\n' "$R" | mask | sed 's/^/    /'
[ $rc -eq 0 ] && printf '%s' "$R" | grep -q '^ROLES readWrite@idurar$' || stop "the idurar user was not confirmed (above); backend/.env not changed"
unset MA_P

echo "[3/6] IDURAR backend/.env"
if [ -f "$B/.env" ]; then cp -p "$B/.env" "$BK/idurar-backend.env.$(date +%Y%m%d-%H%M%S)"; echo "+ cp -p backend/.env $BK/   (backup)"; fi
LINE="DATABASE=\"mongodb://idurar:$IPW@127.0.0.1:27017/idurar?authSource=idurar&tls=true&tlsAllowInvalidCertificates=true&directConnection=true\"" \
python3 - "$B/.env" <<'PY'
import os, re, secrets, sys
p = sys.argv[1]; line = os.environ["LINE"]
try: lines = open(p).read().splitlines()
except FileNotFoundError: lines = []
out, jwt, changed = [], None, False
for item in lines:
    if re.match(r"\s*DATABASE\s*=", item):
        changed |= item.strip() != line; continue
    m = re.match(r"\s*JWT_SECRET\s*=\s*[\"']?([^\"']*)", item)
    if m:
        if jwt is None and m.group(1): jwt = m.group(1)
        continue
    out.append(item)
new_jwt = jwt is None
if new_jwt: jwt = secrets.token_urlsafe(48)
if not any(re.match(r"\s*DATABASE\s*=", i) for i in lines): changed = True
out = [line] + out + ["JWT_SECRET=" + jwt]
fd = os.open(p, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, "w") as f: f.write("\n".join(out) + "\n")
os.chmod(p, 0o600)
print("    DATABASE " + ("written" if changed else "already right") + " (127.0.0.1:27017/idurar, TLS); JWT key " + ("new (hidden)" if new_jwt else "kept"))
PY
unset LINE IPW
echo "    backend/.env mode $(stat -c %a "$B/.env")"

echo "[4/6] Packages (npm install only where they do not load)"
need() { ( cd "$1" && node -e "$2" ) >/dev/null 2>&1; }
for part in backend frontend; do
  case $part in backend) chk='require("dotenv");require("mongoose")';; frontend) chk='require("vite");require("react");require("react-dom")';; esac
  if need "$APP/$part" "$chk"; then echo "    $part packages load -- not reinstalled"; continue; fi
  echo "+ (cd $part && npm install --no-audit --no-fund)   (log $LG/idurar-npm-$part.log; a few minutes)"
  if ! ( cd "$APP/$part" && npm install --no-audit --no-fund > "$LG/idurar-npm-$part.log" 2>&1 ); then
    echo "+ (cd $part && npm install --no-audit --no-fund --ignore-scripts)"
    ( cd "$APP/$part" && npm install --no-audit --no-fund --ignore-scripts >> "$LG/idurar-npm-$part.log" 2>&1 )
  fi
  need "$APP/$part" "$chk" && echo "    $part packages load" || { tail -8 "$LG/idurar-npm-$part.log" | sed 's/^/    /'; stop "$part packages still do not load"; }
done

echo "[5/6] IDURAR's own setup (only if no admin yet)"
echo "+ node: connect with IDURAR's settings (backend/.env) and count admins"
N="$(cd "$B" && node -e '
require("dotenv").config({ path: ".env" });
require("mongoose").connect(process.env.DATABASE, { serverSelectionTimeoutMS: 15000 })
 .then(async (m) => { console.log(await m.connection.db.collection("admins").countDocuments()); process.exit(0); })
 .catch((e) => { console.error("connect failed: " + e.message.replace(/\/\/[^@]*@/, "//****@")); process.exit(1); });' 2>&1 | tail -1)"
echo "    admins: $N"
case "$N" in
  0) echo "+ (cd backend && npm run setup)   (log $LG/idurar-setup.log)"
     ( cd "$B" && npm run setup > "$LG/idurar-setup.log" 2>&1 ) || { tail -10 "$LG/idurar-setup.log" | mask | sed 's/^/    /'; stop "IDURAR setup failed"; }
     tail -4 "$LG/idurar-setup.log" | mask | sed 's/^/    /';;
  [1-9]*) echo "    setup was done before -- not run again";;
  *) stop "IDURAR could not log in to its database: $N";;
esac

echo "[6/6] Start IDURAR"
if up $API_PORT; then echo "    backend already listening on $API_PORT"
else
  echo "+ (cd backend && setsid nohup node src/server.js &)   (log $LG/idurar-backend.log)"
  ( cd "$B" && setsid nohup node src/server.js >> "$LG/idurar-backend.log" 2>&1 < /dev/null & )
  wait_port $API_PORT 90 backend && echo "    backend on $API_PORT" || { why $API_PORT "$LG/idurar-backend.log" "^node src/server.js"; stop "backend did not start within 90 s"; }
fi
if up $WEB_PORT; then echo "    frontend already listening on $WEB_PORT"
else
  echo "+ (cd frontend && setsid nohup npm run dev &)   (log $LG/idurar-frontend.log)"
  ( cd "$F" && setsid nohup npm run dev >> "$LG/idurar-frontend.log" 2>&1 < /dev/null & )
  wait_port $WEB_PORT 120 frontend && echo "    frontend on $WEB_PORT" || { why $WEB_PORT "$LG/idurar-frontend.log" "vite"; stop "frontend did not start within 120 s"; }
fi
echo "+ curl -s -o /dev/null -w %{http_code} http://127.0.0.1:$WEB_PORT/"; echo "    $(curl -s -o /dev/null -m 10 -w '%{http_code}' http://127.0.0.1:$WEB_PORT/ || echo 000)"
echo "RESULT=OK"
RS_BODY

step "0. Where this runs"
L="$REPO/local/machines.env"; [ -f "$L" ] && . "$L"
WUSER="${RS_WIN_USER:-}"; LAN_IP="${RS_LAN_IP:-}"
[ -n "$WUSER" ] && [[ "$LAN_IP" =~ ^[0-9.]+$ ]] || { echo "RS_WIN_USER and RS_LAN_IP must be set in local/machines.env. Nothing changed."; exit 1; }
echo "Mac $(hostname -s) -> laptop $LAPTOP ($LAN_IP), WSL $DISTRO user $WUSER"
echo "+ ssh -o ConnectTimeout=8 $LAPTOP echo ok"
ssh -o ConnectTimeout=8 "$LAPTOP" echo ok >/dev/null 2>&1 || { echo "The laptop is not reachable (asleep or offline?). Nothing changed."; exit 1; }
echo "  reachable"

step "1. RunShore now"
echo "+ curl $API"
S_NEW="$(rs_state $NAME)"; S_OLD="$(rs_state $OLD)"
[ "$S_NEW" = down ] && { echo "RunShore's backend does not answer on 127.0.0.1:8080. Start it (scripts/runtime/manage-stack.sh), then run this again. Nothing changed."; exit 1; }
echo "  $NAME: $S_NEW"; echo "  $OLD: $S_OLD"
OLDSECRET=""
for f in "$REPO/shared/secrets/runtime/observe/$OLD.env" "$REPO/shared/secrets/runtime/observe/$NAME.env" "$REPO/shared/secrets/runtime/customer-$OLD.env"; do [ -f "$f" ] && grep -q '^CUSTOMER_DB_PASS_B64=' "$f" && { OLDSECRET="$f"; break; }; done
if [ "$S_NEW" = absent ]; then
  [ -n "$OLDSECRET" ] || { echo "No stored runshore_monitor password found (shop-mongodb's). Run runshore-customer-mongodb-wsl.sh once, then this. Nothing changed."; exit 1; }
  echo "  runshore_monitor password: stored in ${OLDSECRET#$REPO/} (used on stdin, not shown)"
fi

step "2. What will change"
echo "  Laptop (WSL, your user): MongoDB database idurar + user idurar (readWrite on idurar only);"
echo "    IDURAR backend/.env (backup first, mode 600); npm install only if needed; IDURAR setup only"
echo "    if no admin; start IDURAR backend :8888 and frontend :3000 if not running"
echo "  RunShore: add $NAME (customer $CUSTOMER, $LAN_IP:$PORT, database $DBNAME, runshore_monitor), Test"
ask "Go ahead?" || { echo "Not done. Nothing changed."; exit 0; }
DROP=0
if [ "$S_OLD" != absent ]; then
  echo
  echo "  $OLD (customer shop, 500 made-up orders) is replaced by $NAME."
  ask "Also unregister and remove $OLD from RunShore and drop database 'shop' on the laptop?" && DROP=1
fi

step "3. Laptop: IDURAR on the customer MongoDB"
W='IFS= read -r a; IFS= read -r b; bash <(printf "%s" "$b" | base64 -d) "$a"'
WB64="$(printf '%s' "$W" | base64 | tr -d '\n')"
echo "+ ssh $LAPTOP wsl.exe -d $DISTRO --user $WUSER --exec /bin/bash -lc \"bash <(echo <wrapper, base64> | base64 -d)\"   (the laptop steps on stdin, one base64 line)"
{ printf '%s\n' "$DROP"; printf '%s\n' "$(printf '%s' "$BODY" | base64 | tr -d '\n')"; } \
  | ssh -o ConnectTimeout=10 "$LAPTOP" wsl.exe -d "$DISTRO" --user "$WUSER" --exec /bin/bash -lc "\"bash <(echo $WB64 | base64 -d)\"" 2>&1 \
  | clean | tee "$WORK/laptop.out" || true
grep -q '^RESULT=OK' "$WORK/laptop.out" || { echo; echo "RESULT: the laptop step did not finish (above). RunShore not changed."; exit 1; }

step "4. RunShore: $NAME"
if [ "$S_NEW" = absent ]; then
  BASE="$(printf '{"customer":"%s","name":"%s","engine":"mongodb","direction":"pull","location":"another","host":"%s","port":%s,"database":"%s","user":"runshore_monitor","owner":"customer"}' "$CUSTOMER" "$NAME" "$LAN_IP" "$PORT" "$DBNAME")"
  echo "+ curl -X POST $API  $BASE + password (from ${OLDSECRET#$REPO/}, on stdin, not shown)"
  python3 -c '
import base64,json,sys
d=json.loads(sys.argv[1]); v=""
for l in open(sys.argv[2]):
    if l.startswith("CUSTOMER_DB_PASS_B64="): v=l.split("=",1)[1].strip().strip("\"'"'"'")
d["password"]=base64.b64decode(v).decode()
sys.stdout.write(json.dumps(d))' "$BASE" "$OLDSECRET" \
    | curl -sS -m 30 -X POST "$API" -H 'Content-Type: application/json' --data-binary @- > "$WORK/save.json" || true
  show_api < "$WORK/save.json"
  grep -q '"error"' "$WORK/save.json" && { echo "RunShore did not accept it (above)."; exit 1; }
else
  echo "  $NAME already in RunShore ($S_NEW) -- kept"
fi
echo "+ curl -X POST $API/$NAME/test"
curl -sS -m 180 -X POST "$API/$NAME/test" -H 'Content-Type: application/json' > "$WORK/test.json" || true
show_api < "$WORK/test.json"
TESTOK=no; ! grep -q '"FAIL"' "$WORK/test.json" && grep -q '"PASS"' "$WORK/test.json" && TESTOK=yes
if [ "$TESTOK" = yes ] && [ "$(rs_state $NAME)" != registered ]; then
  if ask "Register $NAME with PMM now?"; then
    echo "+ curl -X POST $API/$NAME/register"
    curl -sS -m 300 -X POST "$API/$NAME/register" -H 'Content-Type: application/json' | show_api || true
  fi
fi

if [ "$DROP" = 1 ]; then
  step "5. RunShore: remove $OLD"
  if [ "$(rs_state $OLD)" = registered ]; then
    echo "+ curl -X POST $API/$OLD/unregister"
    curl -sS -m 300 -X POST "$API/$OLD/unregister" -H 'Content-Type: application/json' | show_api || true
  fi
  if [ "$(rs_state $OLD)" = unregistered ]; then
    echo "+ curl -X DELETE $API/$OLD"
    curl -sS -m 30 -X DELETE "$API/$OLD" | show_api || true
  fi
  echo "  $OLD: $(rs_state $OLD)"
fi

echo
echo "RESULT: IDURAR runs on the laptop against its customer MongoDB (database idurar)."
echo "  RunShore: $NAME $(rs_state $NAME) (test: $TESTOK); $OLD $(rs_state $OLD)."
echo "  IDURAR on the laptop: http://localhost:3000/  (IDURAR's demo login from its setup: admin@demo.com / admin123)"
echo "Send me this output."
