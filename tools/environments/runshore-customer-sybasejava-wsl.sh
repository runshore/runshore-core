#!/usr/bin/env bash
# =============================================================================
# runshore-customer-sybasejava-wsl.sh
# RUN ON: Mac (any Terminal). Reaches the Windows laptop itself (ssh runshore-laptop,
#   WSL RunShore-Ubuntu-24.04). Asks for your WSL sudo password once (not shown, not saved).
#
# The customer site's Spring Boot app, Customer Orders (version 1's apps/sybase-java), on the
# laptop against the laptop's SAP ASE (run runshore-customer-sybase-wsl.sh first).
#   Laptop (WSL), only after you agree:
#   1. Java 25 and Maven from Ubuntu (openjdk-25-jdk-headless, maven), if missing.
#   2. jConnect 16.1 (jconn42.jar, shipped with ASE in /opt/sap/jConnect-16_1/classes) into your
#      Maven repository, as version 1's setup-sybase-java.sh does.
#   3. Build: mvn -DskipTests package (only when the code is newer than the built JAR).
#   4. Start Customer Orders on :8082 as login runshore_app (SELECT only) against
#      127.0.0.1:5000/runshore_app. The password is read on the laptop from
#      ~/.runshore-customer/sybase-app.env and given in the app's environment, never on a command line.
#   5. Checks: /api/health and /api/summary (order_count, as version 1 counts).
#   6. Smoke test as version 1's deploy.sh does: a bounded workload as runshore_workload (6 cycles,
#      every 3rd rolled back: +4 orders), which stops by itself.
# Idempotent: a running, healthy app is left alone. Nothing committed.
# Output logged under logs/environments/ and copied to the clipboard.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LAPTOP=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04; APP_PORT=8082
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/environments/customer-sybasejava-wsl-$TS.log"; mkdir -p "$(dirname "$LOG")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs-csybj.XXXXXX")"
SUDOPW=""
exec > >(tee "$LOG") 2>&1
step() { echo; echo "=== $* ==="; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
finish() { SUDOPW=""; rm -rf "$WORK"; echo; echo "Log: ${LOG#$REPO/}"; if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi; }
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
# ---- runs INSIDE WSL as root (one sudo call). stdin: line 1 = unused (kept for the shared wrapper) ----
set -u
IFS= read -r _UNUSED || true; unset _UNUSED
x() { echo "+ $*"; "$@"; }
step() { echo; echo "--- $*"; }
fail() { echo "FAIL $*"; exit 0; }
U="${SUDO_USER:-root}"; UHOME="$(getent passwd "$U" | cut -d: -f6)"; [ -n "$UHOME" ] || UHOME=/root
CUST="$UHOME/.runshore-customer"; LG="$CUST/logs"; mkdir -p "$LG"; chown "$U" "$LG"
APP="$UHOME/runshore-v2/apps/sybase-java/application"; JAR="$APP/target/sybase-customer-orders-1.0.0.jar"
JCONN=/opt/sap/jConnect-16_1/classes/jconn42.jar; JV=/usr/lib/jvm/java-25-openjdk-amd64; PORT=8082
up() { ss -ltnH "sport = :$1" 2>/dev/null | grep -q .; }
asuser() { runuser -u "$U" -- env HOME="$UHOME" JAVA_HOME="$JV" PATH="$JV/bin:/usr/bin:/bin" bash -c "$1"; }

step "1. Checks"
up 5000 || fail "ASE is not listening on 5000 (systemctl start runshore-ase; or run runshore-customer-sybase-wsl.sh)"
for f in "$CUST/sybase-app.env" "$CUST/sybase-workload.env" "$APP/pom.xml" "$JCONN"; do [ -r "$f" ] || fail "$f is missing"; done
VER="$(sed -nE 's/.*<sybase\.jdbc\.version>([^<]+)<.*/\1/p' "$APP/pom.xml" | head -1)"
echo "    ASE on 5000, login files, app source, jConnect ($JCONN) present; pom.xml wants jconn42 $VER"

step "2. Java 25 and Maven"
APT="env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a apt-get -o DPkg::Lock::Timeout=120 -y -q"
NEED=""; [ -x "$JV/bin/javac" ] || NEED="openjdk-25-jdk-headless"; command -v mvn >/dev/null || NEED="$NEED maven"
if [ -n "$NEED" ]; then
  echo "+ apt-get update && apt-get install -y $NEED   (log $LG/sybasejava-apt.log)"
  { $APT update && $APT install $NEED; } > "$LG/sybasejava-apt.log" 2>&1 || { tail -8 "$LG/sybasejava-apt.log" | sed 's/^/    /'; fail "package install failed"; }
fi
[ -x "$JV/bin/javac" ] || fail "Java 25 not found at $JV"
echo "    $("$JV/bin/java" -version 2>&1 | head -1)"
echo "    $(mvn -v 2>/dev/null | head -1 | cut -c1-60)"

step "3. jConnect $VER into your Maven repository (as version 1's setup-sybase-java.sh)"
M2="$UHOME/.m2/repository/com/sybase/jconn42/$VER/jconn42-$VER.jar"
if [ -s "$M2" ] && cmp -s "$M2" "$JCONN"; then echo "    already installed ($M2)"
else
  echo "+ mvn -B install:install-file -Dfile=$JCONN -DgroupId=com.sybase -DartifactId=jconn42 -Dversion=$VER -Dpackaging=jar"
  asuser "mvn -q -B org.apache.maven.plugins:maven-install-plugin:3.1.4:install-file -Dfile='$JCONN' -DgroupId=com.sybase -DartifactId=jconn42 -Dversion='$VER' -Dpackaging=jar -DgeneratePom=true" > "$LG/sybasejava-jconn.log" 2>&1 \
    || { tail -8 "$LG/sybasejava-jconn.log" | sed 's/^/    /'; fail "jConnect could not be installed into Maven"; }
  [ -s "$M2" ] || fail "jConnect is not in the Maven repository after the install"
  echo "    installed"
fi

step "4. Build (only when the code is newer than the JAR)"
if [ -s "$JAR" ] && [ -z "$(find "$APP/src" "$APP/pom.xml" -newer "$JAR" -type f 2>/dev/null | head -1)" ]; then echo "    $JAR is up to date"
else
  echo "+ (cd apps/sybase-java/application && mvn -B -DskipTests package)   (first time downloads Spring Boot: a few minutes; log $LG/sybasejava-build.log)"
  asuser "cd '$APP' && mvn -q -B -DskipTests package" > "$LG/sybasejava-build.log" 2>&1 \
    || { grep -E 'ERROR' "$LG/sybasejava-build.log" | head -8 | sed 's/^/    /'; fail "build failed"; }
  [ -s "$JAR" ] || fail "the build made no $JAR"
  echo "    built $(du -h "$JAR" | cut -f1) $JAR"
fi

step "5. Start Customer Orders on :$PORT (login runshore_app)"
health() { curl -s -m 5 "http://127.0.0.1:$PORT/api/health" 2>/dev/null; }
if up $PORT; then
  H="$(health)"; echo "    already listening on $PORT; /api/health: ${H:-no answer}"
  printf '%s' "$H" | grep -qiE 'up|ok|true' || fail "port $PORT is held by something that is not a healthy Customer Orders"
else
  echo "+ (cd application && setsid nohup java -jar target/sybase-customer-orders-1.0.0.jar &)   (env SYBASE_JDBC_URL, SYBASE_DB_USER, SYBASE_DB_PASSWORD from ~/.runshore-customer/sybase-app.env; log $LG/sybasejava-app.log)"
  asuser '
    p="$(sed -n "s/^PASSWORD=//p" "$HOME/.runshore-customer/sybase-app.env")"
    export SYBASE_JDBC_URL="jdbc:sybase:Tds:127.0.0.1:5000/runshore_app" SYBASE_DB_USER=runshore_app SYBASE_DB_PASSWORD="$p"; unset p
    cd "'"$APP"'" && setsid nohup "$JAVA_HOME/bin/java" -jar target/sybase-customer-orders-1.0.0.jar >> "$HOME/.runshore-customer/logs/sybasejava-app.log" 2>&1 < /dev/null &'
  t=0; while [ $t -lt 120 ]; do up $PORT && break; sleep 3; t=$((t + 3)); [ $((t % 15)) -eq 0 ] && echo "    ... not listening on $PORT yet (${t}s of 120s)"; done
  up $PORT || { echo "    log:"; grep -E 'ERROR|Exception|Caused by' "$LG/sybasejava-app.log" | tail -8 | sed 's/^/      /'; fail "Customer Orders did not start within 120 s"; }
  echo "    listening on $PORT"
fi

step "6. Checks"
echo "+ curl http://127.0.0.1:$PORT/api/health"; echo "    $(health | cut -c1-200)"
count() { curl -s -m 10 "http://127.0.0.1:$PORT/api/summary" 2>/dev/null | python3 -c 'import json,sys
try: print(json.load(sys.stdin)["order_count"])
except Exception: print("?")'; }   # version 1's own count (deploy.sh uses /api/summary order_count)
B="$(count)"; echo "+ curl http://127.0.0.1:$PORT/api/summary   -> order_count $B"
[ "$B" != "?" ] || fail "/api/summary did not answer with order_count"

step "7. Smoke test as version 1 (login runshore_workload: 6 cycles, every 3rd rolled back -> +4 orders)"
echo "+ java -jar ... --spring.profiles.active=workload --spring.main.web-application-type=none --runshore.workload.max-cycles=6 --runshore.workload.rollback-every=3 ...   (password from ~/.runshore-customer/sybase-workload.env)"
asuser '
  p="$(sed -n "s/^PASSWORD=//p" "$HOME/.runshore-customer/sybase-workload.env")"
  export SYBASE_JDBC_URL="jdbc:sybase:Tds:127.0.0.1:5000/runshore_app" SYBASE_DB_USER=runshore_workload SYBASE_DB_PASSWORD="$p"; unset p
  L="$HOME/.runshore-customer/logs"
  cd "'"$APP"'" && timeout 150 "$JAVA_HOME/bin/java" -jar target/sybase-customer-orders-1.0.0.jar --spring.profiles.active=workload --spring.main.web-application-type=none \
    --spring.datasource.hikari.maximum-pool-size=2 --spring.datasource.hikari.data-source-properties.APPLICATIONNAME=runshore-sybase-workload \
    --runshore.workload.workers=1 --runshore.workload.pause-ms=2000 --runshore.workload.max-cycles=6 --runshore.workload.max-minutes=5 \
    --runshore.workload.rollback-every=3 --runshore.workload.status-file="$L/sybasejava-workload.status" --runshore.workload.evidence-file="$L/sybasejava-workload-evidence.log" \
    > "$L/sybasejava-workload-smoke.log" 2>&1' ; RC=$?
A="$(count)"
echo "    workload exit $RC; orders $B -> $A"
grep -E 'cycle|commit|rollback' "$LG/sybasejava-workload-evidence.log" 2>/dev/null | tail -4 | sed 's/^/    /' || true
if [ "$RC" != 0 ]; then grep -E 'ERROR|Exception|Caused by' "$LG/sybasejava-workload-smoke.log" | tail -6 | sed 's/^/    /'; fail "the smoke test did not finish cleanly"; fi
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

step "1. Plan"
echo "  Laptop: Java 25 + Maven (if missing), jConnect 16.1 into Maven, build apps/sybase-java (if changed),"
echo "          start Customer Orders on :$APP_PORT as runshore_app, check /api/health and /api/summary,"
echo "          bounded smoke workload as runshore_workload (+4 orders, then it stops)"
ask "Go ahead?" || { echo "Nothing changed."; exit 0; }

step "2. Laptop (as root for the packages; the app runs as $WUSER)"
IFS= read -r -s -p "WSL sudo password for $WUSER on the laptop (not shown, not saved; just Enter if sudo needs none): " SUDOPW < /dev/tty; echo
SUM="$(printf '%s' "$(cat "$WORK/body.sh")" | sha256_stdin)"
[[ "$SUM" =~ ^[0-9a-f]{64}$ ]] || { echo "Could not compute the script checksum. Nothing changed."; exit 1; }
WB64="$(base64 < "$WORK/wrap.sh" | tr -d '\n')"
SPH="$(printf '%s' "$SUDOPW" | sha256_stdin)"
echo "+ ssh $LAPTOP wsl.exe -d $DISTRO --user $WUSER --exec /bin/bash -lc \"bash <(echo <wrapper, base64> | base64 -d) <body sha256>\"   (password and the body on stdin)"
: > "$WORK/laptop.out"
{ printf '%s\n%s\n%s\n' "$SUDOPW" "-" "$SPH"; cat "$WORK/body.sh"; } \
  | ssh -o ConnectTimeout=10 "$LAPTOP" wsl.exe -d "$DISTRO" --user "$WUSER" --exec /bin/bash -lc "\"bash <(echo $WB64 | base64 -d) $SUM\"" 2>&1 \
  | clean | while IFS= read -r line; do printf '%s\n' "$line" >> "$WORK/laptop.out"; printf '    %s\n' "$line"; done
SUDOPW=""
grep -q '^STDIN_OK' "$WORK/laptop.out" || { echo "The laptop did not receive the script intact (see above). Nothing changed there."; exit 1; }
grep -q '^SUDO=refused' "$WORK/laptop.out" && { echo "sudo refused the password. Nothing changed."; exit 1; }
if grep -q '^FAIL' "$WORK/laptop.out" || ! grep -q '^DONE' "$WORK/laptop.out"; then echo; echo "RESULT: a laptop step failed (see above). Send me this output."; exit 1; fi

echo
echo "RESULT: Customer Orders (Spring Boot) runs on the laptop: http://localhost:$APP_PORT/ (open it on the laptop),"
echo "  as runshore_app (SELECT only) against the laptop's ASE; the smoke workload wrote through runshore_workload."
echo "Next: TLS for ASE, then RunShore's Sybase adapter (New Relic + Splunk). Send me this output."
