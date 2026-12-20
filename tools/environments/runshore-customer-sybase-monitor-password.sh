#!/usr/bin/env bash
# =============================================================================
# runshore-customer-sybase-monitor-password.sh
# RUN ON: Mac. Reaches the laptop (ssh runshore-laptop, WSL RunShore-Ubuntu-24.04) and RunShore's
#   backend (127.0.0.1:8080). Asks once to go ahead, and for your WSL sudo password (not shown, not saved).
# Sets a NEW password for the customer site's ASE monitoring login runshore_monitor and makes
# RunShore use it:
#   1. Mac: makes a 24-character password (never shown); sa's password from
#      db-platform/sybase/image/response-file.txt (never shown).
#   2. Laptop (WSL, root): sp_password as sa; proves it by logging in as runshore_monitor;
#      grants SELECT on master..sysquerymetrics (the one table New Relic's nri-db was refused);
#      writes ~/.runshore-customer/sybase-monitor.env (0600).
#   3. RunShore: saves the password into the spring-sybase record (PUT, same details as now).
#   4. RunShore: Test connection, and shows its checks.
# Re-runnable: each run sets a fresh password and keeps everything else as it is.
# Output logged under logs/environments/ and copied to the clipboard. No secret is printed.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LAPTOP=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04; WUSER=baptilin
NAME="${1:-spring-sybase}"; API=http://127.0.0.1:8080/api/v1/observe/customer-databases
RESPONSE="$REPO/db-platform/sybase/image/response-file.txt"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/environments/customer-sybase-monitor-password-$TS.log"; mkdir -p "$(dirname "$LOG")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs-monpw.XXXXXX")"
SUDOPW=""; SAPW=""; NEWPW=""
exec > >(tee "$LOG") 2>&1
step() { echo; echo "=== $* ==="; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
finish() { SUDOPW=""; SAPW=""; NEWPW=""; rm -rf "$WORK"; echo; echo "Log: ${LOG#$REPO/}"; if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi; }
trap finish EXIT
clean() { while IFS= read -r l; do l="${l%$'\r'}"; case "$l" in *post-quantum*|*"store now, decrypt later"*|*"may need to be upgraded"*|*openssh.com/pq*) ;; *) printf '%s\n' "$l";; esac; done; }
sha256_stdin() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -c1-64; else sha256sum | cut -c1-64; fi; }

# ----------------------------------------------------------------- laptop wrapper (WSL user)
# Same wrapper as runshore-customer-sybase-wsl.sh: checks the body's checksum, then one sudo call.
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
# ---- runs INSIDE WSL as root. stdin line 1 = base64 of "sa password<newline>new monitor password" ----
set -u
IFS= read -r PK || PK=""; PK="${PK%$'\r'}"
SAPW="$(printf '%s' "$PK" | base64 -d 2>/dev/null | sed -n 1p)"; NEWPW="$(printf '%s' "$PK" | base64 -d 2>/dev/null | sed -n 2p)"; PK=""
[ -n "$SAPW" ] && [ -n "$NEWPW" ] || { echo "FAIL the passwords did not arrive"; exit 0; }
U="${SUDO_USER:-root}"; UHOME="$(getent passwd "$U" | cut -d: -f6)"; [ -n "$UHOME" ] || UHOME=/root
CUST="$UHOME/.runshore-customer"; SAP=/opt/sap; LOGIN=runshore_monitor
ISQL="$(ls -d $SAP/OCS-16_*/bin/isql 2>/dev/null | head -1)"; [ -x "$ISQL" ] || { echo "FAIL isql not found under $SAP/OCS-16_*"; exit 0; }
sq() { local who="$1" pw="$2" db="${3:-master}"
  { printf '%s\n' "$pw"; cat; } | runuser -u sybase -- env LANG=C LC_ALL=C bash -c ". $SAP/SYBASE.sh >/dev/null 2>&1; exec $ISQL -U$who -SSYBASE -D$db -w2000 -b" 2>&1 | grep -v '^Password:'; }
asa() { sq sa "$SAPW" "${1:-master}"; }

echo "--- a. sa logs in"
echo "+ isql -Usa -SSYBASE   (password on stdin)"
printf 'select "SA_OK"\ngo\n' | asa | grep -q SA_OK || { echo "FAIL sa could not log in"; exit 0; }
echo "    ok"

echo "--- b. $LOGIN exists"
printf 'if exists (select 1 from master..syslogins where name = "%s") print "LOGIN=1" else print "LOGIN=0"\ngo\n' "$LOGIN" | asa | grep -q 'LOGIN=1' \
  || { echo "FAIL login $LOGIN does not exist (run runshore-customer-sybase-wsl.sh first)"; exit 0; }
echo "    yes"

echo "--- c. new password for $LOGIN"
echo "+ exec sp_password <sa>, <new>, $LOGIN   (as sa; values on stdin, not shown)"
R="$(printf 'exec sp_password "%s", "%s", "%s"\ngo\n' "$SAPW" "$NEWPW" "$LOGIN" | asa)"
printf '%s\n' "$R" | grep -iE 'Msg [0-9]+' | sed -E 's/"[^"]*"/"***"/g; s/^/    /' || true
echo "+ isql -U$LOGIN -SSYBASE   (the new password, on stdin)"
printf 'select "MON_OK=" + suser_name()\ngo\n' | sq "$LOGIN" "$NEWPW" master | grep -q "MON_OK=$LOGIN" \
  || { echo "FAIL $LOGIN cannot log in with the new password"; exit 0; }
echo "    $LOGIN logs in with the new password"

echo "--- d. SELECT on master..sysquerymetrics for $LOGIN (nri-db reads it)"
cat <<SQL | asa master | grep -E 'ADDUSER|GRANT|Msg' | sed 's/^/    /'
if not exists (select 1 from master..sysusers where name = "$LOGIN")
begin
  exec sp_adduser "$LOGIN"
  print "ADDUSER $LOGIN added as a user of master"
end
else print "ADDUSER $LOGIN already a user of master"
go
grant select on dbo.sysquerymetrics to $LOGIN
go
print "GRANT select on sysquerymetrics to $LOGIN"
go
SQL
printf 'select "SQM_OK=" + convert(varchar(10), count(*)) from master..sysquerymetrics\ngo\n' | sq "$LOGIN" "$NEWPW" master | grep -q 'SQM_OK=' \
  && echo "    $LOGIN can read sysquerymetrics" || echo "    WARN $LOGIN still cannot read sysquerymetrics (nri-db skips that one query)"

echo "--- e. $CUST/sybase-monitor.env"
mkdir -p "$CUST"; chown "$U" "$CUST"; chmod 700 "$CUST"
( umask 077; printf 'LOGIN=%s\nPASSWORD=%s\nSERVER=SYBASE\nPORT=5000\nDATABASE=master\n' "$LOGIN" "$NEWPW" > "$CUST/sybase-monitor.env" ); chown "$U" "$CUST/sybase-monitor.env"
echo "    written (0600, password not shown)"
SAPW=""; NEWPW=""
echo "DONE"
RS_EOF_BODY

step "1. Mac: passwords (not shown)"
echo "+ read SY_CFG_ASE_PASSWORD from ${RESPONSE#$REPO/}"
SAPW="$(sed -n 's/^SY_CFG_ASE_PASSWORD=//p' "$RESPONSE" | tail -1)"; [ -n "$SAPW" ] || { echo "SY_CFG_ASE_PASSWORD not found. Nothing changed."; exit 1; }
echo "+ python3 secrets: new 24-character password for runshore_monitor"
export NEWPW; NEWPW="$(python3 -c 'import secrets,string; print("".join(secrets.choice(string.ascii_letters+string.digits) for _ in range(24)))')"
echo "+ curl $API   (spring-sybase's current details)"
curl -sS -m 10 "$API" > "$WORK/list.json" || { echo "RunShore's backend is not answering on 8080. Nothing changed."; exit 1; }
python3 - "$WORK/list.json" "$NAME" > "$WORK/rec.json" <<'PY' || { echo "$NAME is not in RunShore's customer databases: add it in the UI first (Customer -> Databases -> Add). Nothing changed."; exit 1; }
import json,sys
d=json.load(open(sys.argv[1])); r=[x for x in d.get("databases",[]) if x.get("name")==sys.argv[2]]
if not r: sys.exit(1)
print(json.dumps(r[0]))
PY
python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); print("    record: %s  engine %s  %s:%s  database %s  account %s" % (r.get("name"),r.get("engine"),r.get("host"),r.get("port"),r.get("database") or "-",r.get("user")))' "$WORK/rec.json"
ask "Set a new password for runshore_monitor on the laptop's ASE and save it in RunShore's $NAME record?" || { echo "Nothing changed."; exit 0; }

step "2. Laptop: ASE (as root)"
IFS= read -r -s -p "WSL sudo password for $WUSER on the laptop (not shown, not saved; just Enter if sudo needs none): " SUDOPW < /dev/tty; echo
SUM="$(printf '%s' "$(cat "$WORK/body.sh")" | sha256_stdin)"
WB64="$(base64 < "$WORK/wrap.sh" | tr -d '\n')"
SPH="$(printf '%s' "$SUDOPW" | sha256_stdin)"
PK="$(printf '%s\n%s\n' "$SAPW" "$NEWPW" | base64 | tr -d '\n')"
echo "+ ssh $LAPTOP wsl.exe -d $DISTRO --user $WUSER --exec /bin/bash -lc \"bash <(echo <wrapper> | base64 -d) <body sha256>\"   (passwords and the body on stdin)"
: > "$WORK/laptop.out"
{ printf '%s\n%s\n%s\n' "$SUDOPW" "$PK" "$SPH"; cat "$WORK/body.sh"; } \
  | ssh -o ConnectTimeout=10 "$LAPTOP" wsl.exe -d "$DISTRO" --user "$WUSER" --exec /bin/bash -lc "\"bash <(echo $WB64 | base64 -d) $SUM\"" 2>&1 \
  | clean | while IFS= read -r line; do printf '%s\n' "$line" >> "$WORK/laptop.out"; printf '    %s\n' "$line"; done
SUDOPW=""; PK=""; SAPW=""
grep -q '^STDIN_OK' "$WORK/laptop.out" || { echo "The laptop did not receive the script intact. Nothing changed."; exit 1; }
grep -q '^SUDO=refused' "$WORK/laptop.out" && { echo "sudo refused the password. Nothing changed."; exit 1; }
if grep -q '^FAIL' "$WORK/laptop.out" || ! grep -q '^DONE' "$WORK/laptop.out"; then echo; echo "RESULT: a laptop step failed (above). RunShore's record was NOT changed."; exit 1; fi

step "3. RunShore: save the new password in $NAME"
python3 - "$WORK/rec.json" > "$WORK/edit.json" <<'PY'
import json,os,sys
r=json.load(open(sys.argv[1]))
print(json.dumps({"customer":r.get("customer",""),"environment":r.get("environment",""),"location":r.get("location",""),
  "host":r.get("host",""),"port":int(r.get("port") or 0),"database":r.get("database",""),"user":r.get("user",""),
  "password":os.environ["NEWPW"]}))
PY
echo "+ curl -X PUT $API/$NAME   (same details, new password; body not shown)"
CODE="$(curl -sS -m 20 -o "$WORK/put.out" -w '%{http_code}' -X PUT -H 'Content-Type: application/json' --data-binary @"$WORK/edit.json" "$API/$NAME")"
rm -f "$WORK/edit.json"; NEWPW=""
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("    HTTP '"$CODE"':", d.get("message") or d.get("error") or d)' "$WORK/put.out" 2>/dev/null || echo "    HTTP $CODE"
[ "$CODE" = 200 ] || { echo "RESULT: ASE has the new password but RunShore did not save it. Send me this output."; exit 1; }

step "4. RunShore: Test connection"
echo "+ curl -X POST $API/$NAME/test"
curl -sS -m 300 -X POST "$API/$NAME/test" > "$WORK/test.out" || true
python3 - "$WORK/test.out" <<'PY'
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: print("    (no JSON answer)"); sys.exit(0)
for c in d.get("checks") or []: print("    %-5s %s" % (c.get("status","").upper(), c.get("text","")))
print("    " + str(d.get("message") or d.get("error") or ""))
PY
echo
echo "Next: if the Test passed, re-run the New Relic registration once the NRII- insert key is saved in Admin."
