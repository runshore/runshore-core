#!/usr/bin/env bash
# =============================================================================
# runshore-v2-laptop-dump-sybase.sh   (Inhouse step 2: the customer's ASE dump, for INHOUSE > Import)
# RUN ON: Mac. Reaches the laptop (ssh runshore-laptop, WSL RunShore-Ubuntu-24.04), as the laptop's
#   ASE setup script does (tools/environments/runshore-customer-sybase-wsl.sh). Asks for your WSL sudo
#   password once (not shown, not saved). The sa password comes from db-platform/sybase/image/
#   response-file.txt on this Mac, on stdin only, never shown.
# The dump itself is version 1's PITR full backup (db-platform/sybase/assessment/kubernetes/backup.sh):
#   Backup Server checked (pgrep backupserver) and, if stopped, started as sybase with RUN_SYBASE_BS;
#   dump database ... with init; file checked.
#   1. Read-only check: service runshore-ase, ASE answers, database runshore_app and its size, free
#      disk, Backup Server running?, SYB_BACKUP -> SYBASE_BS.
#   2. Asks once. Then: Backup Server started if stopped (left running, as PITR does), dump database
#      runshore_app to /var/tmp/runshore-dumps/runshore_app.dmp with init.
#   3. Copied to this Mac (Windows home, then scp), checked by SHA-256; the Windows copy is removed.
# User data is not changed. ASE itself notes the dump time in its system tables and the Backup Server
# writes its own log (as any dump does). Output: logs/customer-dumps/<time>/spring/ (git-ignored) with a
# manifest; log copied to the clipboard.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LAPTOP=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04; DB=runshore_app; APP=spring
RESPONSE="$REPO/db-platform/sybase/image/response-file.txt"
TS="$(date +%Y%m%d-%H%M%S)"; OUTD="$REPO/logs/customer-dumps/$TS"; OUT="$OUTD/$APP"; mkdir -p "$OUT"
LOG="$OUTD/dump-sybase.log"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs-dump.XXXXXX")"
SUDOPW=""; SAPW=""
exec > >(tee "$LOG") 2>&1
step() { echo; echo "=== $* ==="; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
finish() { SUDOPW=""; SAPW=""; rm -rf "$WORK"; echo; echo "Log: ${LOG#$REPO/}"; if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi; }
trap finish EXIT
clean() { while IFS= read -r l; do l="${l%$'\r'}"; case "$l" in *post-quantum*|*"store now, decrypt later"*|*"may need to be upgraded"*|*openssh.com/pq*) ;; *) printf '%s\n' "$l";; esac; done; }
sha256_stdin() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -c1-64; else sha256sum | cut -c1-64; fi; }

# ----------------------------------------------------------------- laptop wrapper (WSL user) -- as the setup script
cat > "$WORK/wrap.sh" <<'RS_EOF_WRAP'
# stdin: line 1 sudo password, line 2 sa password, line 3 sudo password fingerprint, then the body.
# $1 = sha256 of the body (checked before anything runs).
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

# ----------------------------------------------------------------- laptop body (WSL, root); MODE probe | dump
cat > "$WORK/body.tmpl" <<'RS_EOF_BODY'
# ---- runs INSIDE WSL as root. stdin: line 1 = the sa password ----
set -u
IFS= read -r SAPW || SAPW=""; SAPW="${SAPW%$'\r'}"
[ -n "$SAPW" ] || { echo "FAIL the sa password did not arrive"; exit 0; }
MODE=__MODE__; DB=__DB__; SAP=/opt/sap; DIR=/var/tmp/runshore-dumps; FILE=$DIR/$DB.dmp
x() { echo "+ $*"; "$@"; }
step() { echo; echo "--- $*"; }
fail() { echo "FAIL $*"; exit 0; }
ISQL="$(ls -d $SAP/OCS-16_*/bin/isql 2>/dev/null | head -1)"; [ -x "$ISQL" ] || fail "isql not found under $SAP/OCS-16_*"
# isql as a login: password on stdin (first line), the SQL after it (the setup script's sq)
sq() { local who="$1" pw="$2" db="${3:-master}"
  { printf '%s\n' "$pw"; cat; } | runuser -u sybase -- env LANG=C LC_ALL=C bash -c ". $SAP/SYBASE.sh >/dev/null 2>&1; exec $ISQL -U$who -SSYBASE -D$db -w2000 -b" 2>&1 | grep -v '^Password:'; }
asa() { sq sa "$SAPW" "${1:-master}"; }

step "1. Service and server"
echo "+ systemctl is-active runshore-ase"; echo "    $(systemctl is-active runshore-ase 2>/dev/null || true)"
echo "+ isql -Usa -SSYBASE: select @@servername, @@version   (password on stdin)"
V="$(printf 'select "VER=" + @@servername + " " + substring(@@version, 1, 60)\ngo\n' | asa | sed -n 's/^ *VER=//p' | head -1)"
[ -n "$V" ] || fail "ASE (SYBASE, port 5000) is not answering: start it (systemctl start runshore-ase), then run this again"
echo "    $V"

step "2. Database $DB, free disk"
MB="$(printf 'select "MB=" + convert(varchar, sum(size) / (1048576 / @@maxpagesize)) from master..sysusages where dbid = db_id("%s")\ngo\n' "$DB" | asa | sed -n 's/^ *MB=//p' | head -1 | tr -d ' ')"
[[ "$MB" =~ ^[0-9]+$ ]] || fail "database $DB not found on SYBASE"
FREE="$(df -Pm /var/tmp | awk 'NR==2 {print $4}')"
echo "    $DB: ${MB} MB allocated (the dump holds the used pages only); /var/tmp: ${FREE} MB free"
[ "$FREE" -gt $((MB + 200)) ] || fail "not enough free disk in /var/tmp for a dump of up to ${MB} MB"

step "3. Backup Server (version 1's PITR backup.sh: ensure_backup_server)"
echo "+ pgrep -f backupserver"
if pgrep -f "[b]ackupserver" >/dev/null; then BS=running; else BS=stopped; fi
echo "    Backup Server: $BS"
[ -x "$SAP/ASE-16_1/install/RUN_SYBASE_BS" ] && echo "    RUN_SYBASE_BS present" || fail "$SAP/ASE-16_1/install/RUN_SYBASE_BS is missing: the Backup Server was not installed with this ASE"
NET="$(printf 'select "NET=" + srvnetname from master..sysservers where srvname = "SYB_BACKUP"\ngo\n' | asa | sed -n 's/^ *NET=//p' | head -1 | tr -d ' ')"
echo "    SYB_BACKUP -> ${NET:-not defined}"
[ "$NET" = SYBASE_BS ] || fail "SYB_BACKUP does not point at SYBASE_BS (the interfaces entry on port 5001)"
echo "PROBE BS=$BS MB=$MB FREE=$FREE"
[ "$MODE" = probe ] && { echo "DONE"; exit 0; }

if [ "$BS" = stopped ]; then
  step "4. Start the Backup Server (as sybase; left running, as PITR does)"
  echo "+ runuser -u sybase -- nohup $SAP/ASE-16_1/install/RUN_SYBASE_BS > $SAP/ASE-16_1/install/SYBASE_BS.runtime.log &"
  runuser -u sybase -- env LANG=C LC_ALL=C bash -c ". $SAP/SYBASE.sh >/dev/null 2>&1; nohup $SAP/ASE-16_1/install/RUN_SYBASE_BS > $SAP/ASE-16_1/install/SYBASE_BS.runtime.log 2>&1 &"
  for i in $(seq 1 30); do pgrep -f "[b]ackupserver" >/dev/null && break; sleep 2; done
  pgrep -f "[b]ackupserver" >/dev/null || { tail -20 "$SAP/ASE-16_1/install/SYBASE_BS.runtime.log" 2>/dev/null | sed 's/^/      /'; fail "the Backup Server did not start (its log above)"; }
  echo "    Backup Server running"
fi

step "5. dump database $DB to '$FILE' with init   (version 1's PITR full backup)"
x mkdir -p "$DIR"; x chown sybase:sybase "$DIR"; x chmod 755 "$DIR"; rm -f "$FILE"
OUTSQL="$(printf "use master\ngo\ndump database %s to '%s' with init\ngo\n" "$DB" "$FILE" | asa)"
printf '%s\n' "$OUTSQL" | grep -iE 'Backup Server: [0-9.]+: (Dump|Database|DUMP is complete)|complete' | head -6 | sed 's/^/      /'
if printf '%s\n' "$OUTSQL" | grep -qE 'Msg [0-9]+, Level (1[6-9]|2[0-9])'; then
  printf '%s\n' "$OUTSQL" | grep -A2 -E 'Msg [0-9]+, Level (1[6-9]|2[0-9])' | head -6 | sed 's/^/      /'; fail "ASE refused the dump (above)"; fi
[ -s "$FILE" ] || fail "the dump file was not created"
chmod 644 "$FILE"
echo "DUMPFILE $FILE $(stat -c %s "$FILE") $(sha256sum "$FILE" | cut -c1-64)"
echo "DONE"
RS_EOF_BODY

body() { sed -e "s/__MODE__/$1/" -e "s/__DB__/$DB/" "$WORK/body.tmpl" > "$WORK/body-$1.sh"; }
send() { # send probe|dump -> output in $WORK/laptop-$1.out
  local SUM WB64 SPH
  SUM="$(printf '%s' "$(cat "$WORK/body-$1.sh")" | sha256_stdin)"; WB64="$(base64 < "$WORK/wrap.sh" | tr -d '\n')"; SPH="$(printf '%s' "$SUDOPW" | sha256_stdin)"
  echo "+ ssh $LAPTOP wsl.exe -d $DISTRO --user $WUSER --exec /bin/bash -lc \"bash <(echo <wrapper, base64> | base64 -d) <body sha256>\"   (mode $1; passwords and the body on stdin)"
  : > "$WORK/laptop-$1.out"
  { printf '%s\n%s\n%s\n' "$SUDOPW" "$SAPW" "$SPH"; cat "$WORK/body-$1.sh"; } \
    | ssh -o ConnectTimeout=10 "$LAPTOP" wsl.exe -d "$DISTRO" --user "$WUSER" --exec /bin/bash -lc "\"bash <(echo $WB64 | base64 -d) $SUM\"" 2>&1 \
    | clean | while IFS= read -r line; do printf '%s\n' "$line" >> "$WORK/laptop-$1.out"; printf '    %s\n' "$line"; done
  grep -q '^STDIN_OK' "$WORK/laptop-$1.out" || { echo "The laptop did not receive the script intact (above). Nothing changed there."; exit 1; }
  grep -q '^SUDO=refused' "$WORK/laptop-$1.out" && { echo "sudo refused the password. Nothing changed."; exit 1; }
  if grep -q '^FAIL' "$WORK/laptop-$1.out" || ! grep -q '^DONE' "$WORK/laptop-$1.out"; then echo; echo "RESULT: a laptop step failed (above). Send me this output."; exit 1; fi
}

# ======================================================================== Mac
step "0. Where this runs"
L="$REPO/local/machines.env"; [ -f "$L" ] && . "$L"
WUSER="${RS_WIN_USER:-}"
[ -n "$WUSER" ] || { echo "RS_WIN_USER must be set in local/machines.env. Nothing changed."; exit 1; }
echo "Mac $(hostname -s) -> laptop $LAPTOP, WSL $DISTRO user $WUSER"
echo "+ ssh -o ConnectTimeout=8 $LAPTOP echo ok"
ssh -o ConnectTimeout=8 "$LAPTOP" echo ok >/dev/null 2>&1 || { echo "The laptop is not reachable (asleep, restarting or offline?). Nothing changed."; exit 1; }
echo "  reachable"
[ -f "$RESPONSE" ] || { echo "${RESPONSE#$REPO/} is missing (it holds the sa password). Nothing changed."; exit 1; }
SAPW="$(sed -n 's/^SY_CFG_ASE_PASSWORD=//p' "$RESPONSE" | tail -1)"; [ -n "$SAPW" ] || { echo "SY_CFG_ASE_PASSWORD not found in the response file. Nothing changed."; exit 1; }
echo "  sa password: from ${RESPONSE#$REPO/} (not shown)"
wsl() { ssh -o ConnectTimeout=10 "$LAPTOP" wsl.exe -d "$DISTRO" --user "$WUSER" --exec "$@" 2>&1 | clean; }
IFS= read -r -s -p "WSL sudo password for $WUSER on the laptop (not shown, not saved; just Enter if sudo needs none): " SUDOPW < /dev/tty; echo

step "1. Laptop: read-only check"
body probe; send probe
P="$(grep '^PROBE ' "$WORK/laptop-probe.out" | tail -1)"; BS="$(printf '%s' "$P" | sed -n 's/.*BS=\([a-z]*\).*/\1/p')"

step "2. Plan"
[ "$BS" = stopped ] && echo "  Start the Backup Server SYBASE_BS (port 5001) as sybase; it stays running, as after a PITR backup."
echo "  dump database $DB to '/var/tmp/runshore-dumps/$DB.dmp' with init (user data is not changed)."
echo "  Copy it to this Mac: ${OUT#$REPO/}/ (checked by SHA-256)."
ask "Go ahead?" || { echo "Nothing changed."; exit 0; }

step "3. Laptop: dump"
body dump; send dump
read -r _ RFILE RSIZE RSHA < <(grep '^DUMPFILE ' "$WORK/laptop-dump.out" | tail -1)
[ -n "${RSHA:-}" ] || { echo "The laptop did not report the dump file. Nothing copied."; exit 1; }
SUDOPW=""; SAPW=""

step "4. Copy to this Mac (Windows home, then scp)"
echo "+ ssh $LAPTOP cmd /c echo %USERPROFILE%"
WINHOME="$(ssh -o ConnectTimeout=10 "$LAPTOP" cmd /c echo %USERPROFILE% 2>&1 | clean | tr -d '\r"' | grep -E '^[A-Za-z]:\\' | tail -1 || true)"
[ -n "$WINHOME" ] || { echo "Could not read the Windows home folder on the laptop. The dump stays on the laptop: $RFILE"; exit 1; }
WINFILE="$(wsl /usr/bin/wslpath -u "$WINHOME\\runshore-dump-$DB.dmp" | tail -1 || true)"
echo "+ (laptop WSL) cp $RFILE $WINFILE"
wsl /bin/cp "$RFILE" "$WINFILE" >/dev/null || true
echo "+ scp $LAPTOP:runshore-dump-$DB.dmp ${OUT#$REPO/}/$DB.dmp"
scp -q -o ConnectTimeout=10 "$LAPTOP:runshore-dump-$DB.dmp" "$OUT/$DB.dmp" < /dev/null || { echo "The copy from the laptop failed (above). The dump stays on the laptop: $RFILE"; exit 1; }
echo "+ (laptop WSL) rm $WINFILE"
wsl /bin/rm -f "$WINFILE" >/dev/null || true
GOT="$(sha256_stdin < "$OUT/$DB.dmp")"; SIZE="$(wc -c < "$OUT/$DB.dmp" | tr -d ' ')"
[ "$GOT" = "$RSHA" ] && [ "$SIZE" = "$RSIZE" ] || { echo "The copy is not intact (sha256 $GOT, $SIZE bytes; laptop $RSHA, $RSIZE bytes). Run this again."; exit 1; }
echo "  arrived intact: $SIZE bytes, sha256 matches the laptop's"
V="$(grep -E '^ +SYBASE ' "$WORK/laptop-probe.out" | head -1 | sed 's/^ *//')"
cat > "$OUT/manifest.txt" <<EOF
application: $APP (Customer Orders, Spring Boot)
engine: sybase
server: ${V:-SYBASE}
source version for INHOUSE > Import: 16.1
database: $DB
file: $DB.dmp
bytes: $SIZE
sha256: $GOT
taken: $TS on $LAPTOP (WSL $DISTRO), dump database ... with init (version 1's PITR full backup)
EOF
echo "+ cat ${OUT#$REPO/}/manifest.txt"; sed 's/^/    /' "$OUT/manifest.txt"

step "RESULT"
echo "  Dump ready for INHOUSE > Import: ${OUT#$REPO/}/$DB.dmp (engine Sybase ASE, 16.1 -> 16.1)."
echo "  The laptop keeps its copy in /var/tmp/runshore-dumps (overwritten by the next run)."
