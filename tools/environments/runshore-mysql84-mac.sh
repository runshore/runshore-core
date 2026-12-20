#!/usr/bin/env bash
# =============================================================================
# runshore-mysql84-mac.sh   (MySQL 8.4 LTS client tools + MySQL Shell on the Mac)
# RUN ON: Mac. Homebrew: mysql-client@8.4 (mysql, mysqldump, mysqladmin, mysqlcheck) and the
# mysql-shell cask (mysqlsh). No MySQL server is installed or started; no service is stopped.
#   1. Shows which mysql / mysqlsh are in use now.
#   2. Installs what is missing (idempotent).
#   3. Asks before making 8.4 the default mysql (one marked PATH line in ~/.bash_profile and ~/.zprofile).
#      RunShore's backend uses the first mysql on PATH: restart RunShore afterwards.
#   4. Verifies in a new login shell.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/environments/mysql84-mac-$TS.log"; mkdir -p "$(dirname "$LOG")"
exec > >(tee "$LOG") 2>&1
step() { echo; echo "=== $* ==="; }
run()  { echo "+ $*"; "$@"; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
finish() { echo; echo "Log: ${LOG#$REPO/}"; sleep 0.3; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; }
trap finish EXIT
MARK="# runshore-mysql84-mac: MySQL 8.4 LTS client first on PATH"

step "1. Now"
command -v brew >/dev/null || { echo "  Homebrew is not installed. Nothing changed."; exit 1; }
echo "+ command -v mysql; mysql --version"; echo "  $(command -v mysql 2>/dev/null || echo 'no mysql')  $(mysql --version 2>/dev/null || true)"
echo "+ command -v mysqlsh; mysqlsh --version"; echo "  $(command -v mysqlsh 2>/dev/null || echo 'no mysqlsh')  $(mysqlsh --version 2>/dev/null | head -1 || true)"

step "2. Install (only what is missing)"
if brew list --formula mysql-client@8.4 >/dev/null 2>&1; then echo "  mysql-client@8.4 already installed"; else run brew install mysql-client@8.4; fi
if brew list --cask mysql-shell >/dev/null 2>&1 || command -v mysqlsh >/dev/null 2>&1; then echo "  MySQL Shell already installed"; else run brew install --cask mysql-shell; fi
BIN="$(brew --prefix mysql-client@8.4)/bin"; echo "  8.4 client: $BIN  ($("$BIN/mysql" --version 2>/dev/null))"

step "3. Default mysql"
CUR="$(command -v mysql 2>/dev/null || true)"
if [ "$CUR" = "$BIN/mysql" ]; then echo "  8.4 is already the first mysql on PATH"
else
  echo "  first mysql on PATH now: ${CUR:-none}"
  if ask "Put the MySQL 8.4 client first on PATH (login shells; RunShore uses it after a restart)?"; then
    for f in "$HOME/.bash_profile" "$HOME/.zprofile"; do
      [ -f "$f" ] || { [ "$f" = "$HOME/.bash_profile" ] || continue; touch "$f"; }
      if grep -qF "$MARK" "$f"; then echo "  $f: already set"
      else cp -p "$f" "$f.bak-$TS"; printf '\n%s\nexport PATH="%s:$PATH"\n' "$MARK" "$BIN" >> "$f"; echo "+ append PATH line to $f (backup $f.bak-$TS)"; fi
    done
  else echo "  PATH not changed (use $BIN/mysql directly)"; fi
fi

step "4. Verify (new login shell)"
echo "+ bash -lc 'mysql --version; mysqldump --version; mysqlsh --version'"
bash -lc 'echo "  $(command -v mysql)  $(mysql --version)"; echo "  $(mysqldump --version)"; echo "  $(mysqlsh --version 2>/dev/null | head -1)"' 2>&1
echo; echo "RESULT: MySQL 8.4 client tools ready. Restart RunShore so its backend picks up the 8.4 client."
