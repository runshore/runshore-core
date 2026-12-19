#!/usr/bin/env bash
###############################################################################
# scripts/install/linux_host.sh -- deploy / validate / destroy RunShore on a Linux host
#
# WHERE TO RUN: on the Linux host itself, from the RunShore folder, as your normal
# user (sudo is asked for when needed). Any Ubuntu 24.04/22.04 or Debian 12 machine
# with systemd: a VM on VMware, Hyper-V or VirtualBox, a cloud VM, Lima, or WSL 2.
#
#   bash scripts/install/linux_host.sh deploy     # setup/setup.sh: tools, wizard, start-at-boot service
#   bash scripts/install/linux_host.sh validate   # read-only health check (PASS / WARN / FAIL)
#   bash scripts/install/linux_host.sh destroy    # asks y; removes the service, stops RunShore,
#                                                 # removes the tools the installer added
# Options: destroy --yes  (no question; for scripted teardowns)
#
# destroy never deletes the RunShore folder or your settings (shared/secrets/runtime/);
# it prints the command to delete them yourself. Re-runnable.
# Log: logs/environments/linux-host-<action>-<time>.log
###############################################################################
set -u
ACTION="${1:-}"; YES=no; [ "${2:-}" = --yes ] && YES=yes
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
case "$ACTION" in deploy|validate|destroy) ;; *) sed -n '3,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2;; esac
[ "$(id -u)" -eq 0 ] && { echo "Run this as your normal user, not root (sudo is asked for when needed)."; exit 1; }
TS=$(date +%Y%m%d-%H%M%S); mkdir -p "$REPO/logs/environments"
LOG="$REPO/logs/environments/linux-host-$ACTION-$TS.log"
finish() { echo; echo "Log: $LOG"
  for c in pbcopy wl-copy xclip; do command -v $c >/dev/null && { [ $c = xclip ] && xclip -sel c < "$LOG" || $c < "$LOG"; } 2>/dev/null && { echo "Log copied to the clipboard."; break; }; done
  exit "${1:-0}"; }

if [ "$ACTION" = deploy ]; then
  echo "+ bash setup/setup.sh   (interactive: tools, then the setup screens, then the start-at-boot service)"
  echo "  log of this wrapper: $LOG"; echo "deploy started $TS (interactive setup; see the screen)" > "$LOG"
  bash "$REPO/setup/setup.sh"; rc=$?
  echo "setup.sh exit code: $rc" >> "$LOG"
  echo; echo "Next: bash scripts/install/linux_host.sh validate"; exit $rc
fi

exec > >(tee "$LOG") 2>&1
FAILS=0; WARNS=0
row() { printf '  %-5s %-22s %s\n' "$1" "$2" "$3"; case "$1" in FAIL) FAILS=$((FAILS+1));; WARN) WARNS=$((WARNS+1));; esac; }
http() { curl -s -o /dev/null --max-time 5 -w '%{http_code}' "$1" 2>/dev/null || echo 000; }

if [ "$ACTION" = validate ]; then
  echo "==== RunShore Linux host: validate (read-only)"
  echo "  host: $(hostname)   user: $(id -un)   repo: $REPO"
  echo; echo "---- Machine"
  . /etc/os-release 2>/dev/null || true
  case "${ID:-}:${VERSION_ID:-}" in ubuntu:24.04|ubuntu:22.04|debian:12) row PASS "operating system" "${PRETTY_NAME:-?}";;
    ubuntu:*|debian:*) row WARN "operating system" "${PRETTY_NAME:-?} (tested: Ubuntu 24.04/22.04, Debian 12)";;
    *) row FAIL "operating system" "${PRETTY_NAME:-unknown} (supported: Ubuntu, Debian)";; esac
  grep -qi microsoft /proc/version 2>/dev/null && row INFO "WSL 2" "yes (Windows: the logon task starts it)"
  CPU=$(nproc); [ "$CPU" -ge 4 ] && row PASS "CPUs" "$CPU" || row WARN "CPUs" "$CPU (4 or more recommended)"
  MEM=$(awk '/^MemTotal:/{printf "%d", $2/1048576 + 0.5}' /proc/meminfo); AV=$(awk '/^MemAvailable:/{printf "%d", $2/1024}' /proc/meminfo)
  [ "$MEM" -ge 8 ] && row PASS "memory" "${MEM} GB (available now ${AV} MB)" || row WARN "memory" "${MEM} GB (8 GB or more recommended; available now ${AV} MB)"
  DF=$(df -Pk "$REPO" | awk 'NR==2{printf "%d", $4/1048576}')
  [ "$DF" -ge 20 ] && row PASS "free disk" "${DF} GB" || row WARN "free disk" "${DF} GB (20 GB or more recommended)"
  [ -d /run/systemd/system ] && row PASS "systemd" "running" || row FAIL "systemd" "not running (WSL 2: [boot] systemd=true in /etc/wsl.conf)"

  echo; echo "---- Tools (scripts/install/check_prereqs.sh)"
  echo "+ bash scripts/install/check_prereqs.sh"
  bash "$REPO/scripts/install/check_prereqs.sh" 2>&1 | sed 's/^/  /'; rc=${PIPESTATUS[0]}
  [ "$rc" -eq 0 ] && row PASS "required tools" "all present" || row FAIL "required tools" "missing (see above): bash scripts/install/linux_host.sh deploy"

  echo; echo "---- Database clients and backup tools"
  DB_CLIENTS=(psql pg_dump pg_restore mysql mysqldump mongosh mongodump mongorestore java sqsh)
  DB_MISSING=()
  for tool in "${DB_CLIENTS[@]}"; do command -v "$tool" >/dev/null 2>&1 || DB_MISSING+=("$tool"); done
  [ ${#DB_MISSING[@]} -eq 0 ] && row PASS "database clients" "PostgreSQL, MySQL, MongoDB, SAP ASE and Java tools present" || row FAIL "database clients" "missing: ${DB_MISSING[*]} (run bash setup/setup.sh)"
  command -v crictl >/dev/null 2>&1 && row PASS "containerd CLI" "crictl available" || row FAIL "containerd CLI" "crictl missing (run the Linux prerequisite installer)"

  echo; echo "---- Local Kubernetes (k3s)"
  K=$(systemctl is-active k3s 2>/dev/null); [ "$K" = active ] && row PASS "k3s service" "active" || row FAIL "k3s service" "${K:-not installed}"
  echo "+ kubectl --context k3s get nodes --no-headers   (10 s limit)"
  N=$(timeout 10 kubectl --context k3s get nodes --no-headers 2>&1); echo "$N" | sed 's/^/    /'
  echo "$N" | awk '$2=="Ready"' | grep -q . && row PASS "kubernetes node" "Ready" || row FAIL "kubernetes node" "not Ready (or kubectl has no access)"

  echo; echo "---- RunShore"
  E=$(systemctl is-enabled runshore-stack.service 2>/dev/null); A=$(systemctl is-active runshore-stack.service 2>/dev/null)
  [ "$E" = enabled ] && row PASS "start at boot" "runshore-stack.service enabled" || row WARN "start at boot" "not set up: bash scripts/install/runshore_service_linux.sh install"
  [ "$A" = active ] && row PASS "service" "active" || row INFO "service" "${A:-inactive} (fine if RunShore was started by hand)"
  c=$(http http://127.0.0.1:5173/);        [ "$c" = 200 ] && row PASS "UI :5173" "HTTP 200" || row FAIL "UI :5173" "HTTP $c"
  c=$(http http://127.0.0.1:9999/health);  [ "$c" = 200 ] && row PASS "proxy :9999/health" "HTTP 200" || row FAIL "proxy :9999/health" "HTTP $c"
  c=$(http http://127.0.0.1:8080/health);  [ "$c" = 200 ] && row PASS "backend :8080/health" "HTTP 200" || row FAIL "backend :8080/health" "HTTP $c"

  echo; echo "==== RESULT: $([ $FAILS -eq 0 ] && echo PASS || echo FAIL)   (failures: $FAILS, warnings: $WARNS)"
  [ $FAILS -eq 0 ] && echo "  Open http://127.0.0.1:5173/ in Chrome on this machine."
  finish $([ $FAILS -eq 0 ] && echo 0 || echo 1)
fi

# destroy
echo "==== RunShore Linux host: destroy"
echo "  host: $(hostname)   user: $(id -un)   repo: $REPO"
echo "  This will:"
echo "    1. remove the start-at-boot service (runshore-stack.service)"
echo "    2. stop RunShore (Node proxy, Vite UI, Go backend)"
echo "    3. remove the tools the installer added (scripts/install/uninstall_prereqs_linux.sh;"
echo "       tools that were here before are kept; k3s and its data go if the installer added it)"
echo "  Kept: this folder and your settings (shared/secrets/runtime/)."
if [ "$YES" != yes ]; then
  printf 'Go ahead? (Type y and Enter. Do not paste other commands while this waits.) '
  read -r ANS </dev/tty || ANS=""; [ "$ANS" = y ] || { echo "  Stopped, nothing changed."; finish 0; }
fi
echo; echo "---- 1. service"
echo "+ bash scripts/install/runshore_service_linux.sh remove"
bash "$REPO/scripts/install/runshore_service_linux.sh" remove 2>&1 | grep -vE '^Log:|^$' | sed 's/^/  /'
echo; echo "---- 2. stop RunShore"
echo "+ bash scripts/runtime/manage-stack.sh stop"
bash "$REPO/scripts/runtime/manage-stack.sh" stop 2>&1 | sed 's/^/  /'
echo; echo "---- 3. tools"
echo "+ bash scripts/install/uninstall_prereqs_linux.sh --yes"
bash "$REPO/scripts/install/uninstall_prereqs_linux.sh" --yes 2>&1 | sed 's/^/  /'; U=${PIPESTATUS[0]}
echo; echo "==== RESULT: $([ $U -eq 0 ] && echo OK || echo "CHECK the lines above (uninstaller exit $U)")"
echo "  Still here (by design): $REPO"
echo "  To delete it and its settings too:  rm -rf '$REPO'"
finish $U
