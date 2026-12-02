#!/usr/bin/env bash
# =============================================================================
# runshore-mysql84-linux.sh   (fresh MySQL 8.4 LTS server + client + MySQL Shell)
# RUN ON: Mac (runs itself inside the Lima VM runshore-linux and brings the log back), or directly in a
#         Linux (Ubuntu 24.04) session.
# For a host that already has MySQL 8.0 with data (the customer laptop) use
# tools/environments/runshore-customer-mysql-upgrade.sh instead (backup + rollback); this script refuses.
#
#   1. Checks: Ubuntu, existing MySQL (8.4 -> nothing to do; other version -> stop), port 3306 free.
#   2. MySQL signing key B7B3B788A8D3785C from keyserver.ubuntu.com (MySQL re-issued it with a later expiry;
#      the copy on repo.mysql.com is expired). Fingerprint and expiry checked before use. No unsigned repos.
#   3. Repository mysql-8.4-lts + mysql-tools; apt-get update (errors shown).
#   4. Install mysql-server mysql-client mysql-shell (noninteractive).
#   5. Verify: service, version 8.4.x, port 3306, error log, root login method, mysqlsh.
# Idempotent. Any failure before the install removes the repository file again. Log: logs/environments/.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
if [ "$(uname -s)" = Darwin ]; then   # Mac: run this same script inside the Lima VM
  VM=runshore-linux; MACLOG="$REPO/logs/environments/mysql84-linux-$VM-$TS.log"; mkdir -p "$(dirname "$MACLOG")"
  echo "+ limactl list $VM"
  ST="$(limactl list --format '{{.Status}}' "$VM" 2>/dev/null || true)"
  if [ "$ST" != Running ]; then
    echo "The Linux VM $VM is ${ST:-not found}. Start it with: limactl start $VM"
    echo "(RunShore's manage-stack refuses to restart while this VM runs: stop it again afterwards.) Nothing changed."; exit 1; fi
  echo "+ limactl shell $VM: copy this script to /tmp/runshore-mysql84-linux.sh and run it there"
  limactl shell "$VM" -- bash -c 'cat > /tmp/runshore-mysql84-linux.sh' < "${BASH_SOURCE[0]}"
  RC=0; limactl shell "$VM" -- env RS_LOG_DIR=/tmp/runshore-logs bash /tmp/runshore-mysql84-linux.sh || RC=$?
  echo "+ limactl shell $VM: copy the VM's log back to ${MACLOG#$REPO/}"
  limactl shell "$VM" -- bash -c 'cat "$(ls -t /tmp/runshore-logs/mysql84-linux-*.log | head -1)"' > "$MACLOG" 2>/dev/null || true
  command -v pbcopy >/dev/null && [ -s "$MACLOG" ] && pbcopy < "$MACLOG" && echo "(Output copied to clipboard.)"
  exit "$RC"
fi
[ -f /etc/os-release ] || { echo "This script runs on Ubuntu Linux (or from the Mac). Nothing changed."; exit 1; }
LOGDIR="${RS_LOG_DIR:-$REPO/logs/environments}"; LOG="$LOGDIR/mysql84-linux-$TS.log"; mkdir -p "$LOGDIR"
exec > >(tee "$LOG") 2>&1
FPR=BCA43417C3B485DD128EC6D4B7B3B788A8D3785C
LIST=/etc/apt/sources.list.d/runshore-mysql.list; KEY=/usr/share/keyrings/runshore-mysql.gpg
step() { echo; echo "=== $* ==="; }
run()  { echo "+ $*"; "$@"; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
GH=""
finish() {
  [ -n "$GH" ] && rm -rf "$GH"
  echo; echo "Log: $LOG"
  if command -v clip.exe >/dev/null 2>&1; then clip.exe < "$LOG" && echo "(Output copied to the Windows clipboard.)"
  elif command -v xclip >/dev/null 2>&1; then xclip -selection clipboard < "$LOG" 2>/dev/null && echo "(Output copied to the clipboard.)"; fi
}
trap finish EXIT

step "1. Checks"
. /etc/os-release; echo "  $PRETTY_NAME ($VERSION_CODENAME)"
[ "${ID:-}" = ubuntu ] || { echo "  This script is for Ubuntu. Nothing changed."; exit 1; }
if command -v mysqld >/dev/null 2>&1; then
  V="$(mysqld --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"; echo "  installed: MySQL $V"
  case "$V" in
    8.4.*) echo "  MySQL 8.4 is already installed: checks only (step 5)."; ALREADY=1;;
    *) echo "  MySQL $V is installed. This script only does fresh installs."
       echo "  For an upgrade with backup and rollback use tools/environments/runshore-customer-mysql-upgrade.sh. Nothing changed."; exit 1;;
  esac
else
  echo "  no MySQL server installed"; ALREADY=0
  if ss -ltnH 'sport = :3306' 2>/dev/null | grep -q .; then echo "  port 3306 is already in use (below). Nothing changed."; ss -ltnpH 'sport = :3306' 2>/dev/null | sed 's/^/    /'; exit 1; fi
  echo "  port 3306 free"
fi

if [ "$ALREADY" = 0 ]; then
  ask "Install MySQL 8.4 LTS (server, client, MySQL Shell) on this machine?" || { echo "Nothing changed."; exit 0; }
  echo "+ sudo -v   (sudo password, not shown)"; sudo -v

  step "2. MySQL signing key"
  GH="$(mktemp -d)"; chmod 700 "$GH"
  echo "+ curl https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x$FPR"
  curl -fsSL -m 30 "https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0x$FPR" -o "$GH/key.asc" || { echo "  could not download the key. Nothing changed."; exit 1; }
  gpg --homedir "$GH" --batch --quiet --import "$GH/key.asc" 2>/dev/null || true
  KL="$(gpg --homedir "$GH" --batch --with-colons --fixed-list-mode --list-keys "$FPR" 2>/dev/null || true)"
  KF="$(printf '%s\n' "$KL" | awk -F: '$1=="fpr"{print $10; exit}')"; KV="$(printf '%s\n' "$KL" | awk -F: '$1=="pub"{print $2; exit}')"; KE="$(printf '%s\n' "$KL" | awk -F: '$1=="pub"{print $7; exit}')"
  echo "  fingerprint ${KF:-none}   validity ${KV:-none}   expires $( [ -n "$KE" ] && date -u -d "@$KE" +%Y-%m-%d || echo never)"
  [ "$KF" = "$FPR" ] || { echo "  the MySQL signing key could not be obtained. Nothing changed."; exit 1; }
  if [ "$KV" = e ] || { [ -n "$KE" ] && [ "$KE" -le "$(date +%s)" ]; }; then echo "  the key is still expired on the keyserver. Nothing changed."; exit 1; fi
  echo "+ gpg --export $FPR | sudo tee $KEY"
  gpg --homedir "$GH" --batch --export "$FPR" | sudo tee "$KEY" >/dev/null

  step "3. Repository mysql-8.4-lts + mysql-tools"
  grep -rlE 'repo\.mysql\.com' /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null | grep -v "$LIST" | sed 's/^/  also defined in (not changed): /' || true
  echo "+ sudo tee $LIST"
  printf 'deb [signed-by=%s] http://repo.mysql.com/apt/ubuntu %s mysql-8.4-lts mysql-tools\n' "$KEY" "$VERSION_CODENAME" | sudo tee "$LIST" >/dev/null
  echo "+ sudo apt-get update"
  if ! sudo apt-get update -q > "$GH/update.log" 2>&1 || grep -qE '^(E:|W:.*(NO_PUBKEY|EXPKEYSIG|not signed|Failed to fetch))' "$GH/update.log"; then
    grep -E '^(E:|W:|Err)' "$GH/update.log" | head -8 | sed 's/^/  /'
    echo "+ sudo rm $LIST   (back to how it was)"; sudo rm -f "$LIST"; sudo apt-get update -qq >/dev/null 2>&1 || true
    echo "  apt-get update failed (lines above). Nothing installed."; exit 1
  fi
  echo "  ok; mysql-server candidate $(apt-cache policy mysql-server | awk '/Candidate/{print $2}')"

  step "4. Install"
  echo "+ sudo DEBIAN_FRONTEND=noninteractive apt-get install -y mysql-server mysql-client mysql-shell"
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q mysql-server mysql-client mysql-shell > "$GH/install.log" 2>&1 \
    || { tail -10 "$GH/install.log" | sed 's/^/  /'; echo "  install failed (lines above). Remove with: sudo apt-get remove 'mysql-community-*' mysql-shell; sudo rm $LIST"; exit 1; }
  echo "  installed"
fi

step "5. Verify"
echo "+ systemctl is-active mysql"; echo "  $(systemctl is-active mysql 2>/dev/null || true)"
echo "+ sudo mysql -e 'SELECT VERSION()'"
NV="$(sudo mysql -N -B -e 'SELECT VERSION()' 2>/dev/null || true)"; echo "  server ${NV:-not answering}"
case "$NV" in 8.4.*) ;; *) echo "RESULT: MySQL 8.4 is not answering (see journalctl -u mysql)."; exit 1;; esac
echo "+ ss -ltn sport = :3306"; ss -ltnH 'sport = :3306' | awk '{print "  listening " $4}'
EL=/var/log/mysql/error.log; [ -r "$EL" ] || EL=""
[ -n "$EL" ] && echo "  error log: $(sudo grep -c '\[ERROR\]' "$EL" 2>/dev/null || echo 0) [ERROR] line(s)"
echo "+ sudo mysql -e \"SELECT user, host, plugin FROM mysql.user WHERE user='root'\""
sudo mysql -N -B -e "SELECT CONCAT(user,'@',host,'  ',plugin) FROM mysql.user WHERE user='root'" 2>/dev/null | sed 's/^/  /'
echo "  (auth_socket: root logs in with 'sudo mysql', no password)"
echo "+ mysql --version; mysqlsh --version"
echo "  $(mysql --version 2>/dev/null)"; echo "  $(mysqlsh --version 2>/dev/null | head -1)"
echo; echo "RESULT: MySQL $NV LTS installed and running on port 3306."
