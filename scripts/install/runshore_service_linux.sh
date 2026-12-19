#!/usr/bin/env bash
###############################################################################
# scripts/install/runshore_service_linux.sh -- start RunShore at boot on a Linux host
#
# WHERE TO RUN: on the Linux host itself, from the RunShore folder, as your normal
# user (it asks for sudo). Any Ubuntu/Debian machine with systemd: a VM on VMware,
# Hyper-V or VirtualBox, a cloud VM, a Lima VM, or Ubuntu under WSL 2.
#
#   bash scripts/install/runshore_service_linux.sh install    # add + enable; start now if not running
#   bash scripts/install/runshore_service_linux.sh status     # read-only
#   bash scripts/install/runshore_service_linux.sh remove     # stop + disable + delete the unit
#
# Options: --no-start      install only; RunShore starts at the next boot
#          RUNSHORE_USER=  the user the app runs as (default: you)
#
# The unit runs scripts/runtime/manage-stack.sh start at boot (Node proxy :9999,
# Vite UI :5173, Go backend :8080) after k3s. 'remove' never deletes app files or
# settings; the old unit is kept in logs/backups/. Re-runnable (idempotent).
# Log: logs/environments/runshore-service-<time>.log
###############################################################################
set -u
ACTION="${1:-}"; START=yes; [ "${2:-}" = --no-start ] && START=no
REPO="${RUNSHORE_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
UNIT_NAME=runshore-stack.service; UNIT="${RUNSHORE_UNIT_DIR:-/etc/systemd/system}/$UNIT_NAME"
MS="$REPO/scripts/runtime/manage-stack.sh"
case "$ACTION" in install|status|remove) ;; *) sed -n '3,21p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2;; esac

# Re-run as root (systemd units need it); remember who asked.
if [ "$(id -u)" -ne 0 ] && [ -z "${RUNSHORE_NO_SUDO:-}" ]; then
  echo "+ sudo bash $0 $*   (systemd needs root)"
  exec sudo RUNSHORE_USER="${RUNSHORE_USER:-$(id -un)}" RUNSHORE_REPO="$REPO" bash "$0" "$@"
fi
U="${RUNSHORE_USER:-${SUDO_USER:-$(id -un)}}"

TS=$(date +%Y%m%d-%H%M%S); mkdir -p "$REPO/logs/environments" "$REPO/logs/backups"
id "$U" >/dev/null 2>&1 && chown "$U" "$REPO/logs" "$REPO/logs/environments" "$REPO/logs/backups" 2>/dev/null   # keep the repo user-owned
LOG="$REPO/logs/environments/runshore-service-$TS.log"
exec > >(tee "$LOG") 2>&1
run() { echo "+ $*"; "$@" 2>&1 | sed 's/^/    /'; return "${PIPESTATUS[0]}"; }
code() { curl -s -o /dev/null --max-time 5 -w '%{http_code}' http://127.0.0.1:5173/ 2>/dev/null || echo 000; }
listeners() { for p in 5173 9999 8080; do ss -ltnH "sport = :$p" 2>/dev/null | awk -v p=$p '{print "    listening " $4}'; done; }
finish() { chown "$U" "$LOG" 2>/dev/null; echo; echo "Log: $LOG"
  for c in pbcopy wl-copy xclip; do command -v $c >/dev/null && { [ $c = xclip ] && xclip -sel c < "$LOG" || $c < "$LOG"; } 2>/dev/null && { echo "Log copied to the clipboard."; break; }; done
  exit "${1:-0}"; }

echo "==== RunShore service: $ACTION"
echo "  host: $(hostname)   user: $U   repo: $REPO"
WSL=no; grep -qi microsoft /proc/version 2>/dev/null && WSL=yes; echo "  WSL 2: $WSL"

if [ "$ACTION" = status ]; then
  echo "  unit file : $( [ -f "$UNIT" ] && echo "$UNIT" || echo 'not installed')"
  echo "  enabled   : $(systemctl is-enabled $UNIT_NAME 2>/dev/null || true)"
  echo "  active    : $(systemctl is-active $UNIT_NAME 2>/dev/null || true)"
  echo "  k3s       : $(systemctl is-active k3s 2>/dev/null || true)"
  listeners; echo "  UI http://127.0.0.1:5173/ -> HTTP $(code)"
  systemctl is-active --quiet $UNIT_NAME && echo "RESULT=OK" || echo "RESULT=NOT_RUNNING"; finish 0
fi

[ -d "${RUNSHORE_SYSTEMD_DIR:-/run/systemd/system}" ] || { echo "  systemd is not running on this host."
  [ "$WSL" = yes ] && echo "  WSL 2: add '[boot]' and 'systemd=true' to /etc/wsl.conf, then 'wsl --shutdown' on Windows."
  echo "RESULT=FAIL no systemd"; finish 1; }

if [ "$ACTION" = remove ]; then
  if [ ! -f "$UNIT" ]; then echo "  no unit installed -> nothing to remove (idempotent)"; echo "RESULT=OK"; finish 0; fi
  run cp -p "$UNIT" "$REPO/logs/backups/$UNIT_NAME.removed-$TS"
  run systemctl stop $UNIT_NAME
  run systemctl disable $UNIT_NAME
  run rm -f "$UNIT"
  run systemctl daemon-reload
  echo "  RunShore no longer starts at boot. App files and settings are untouched."
  echo "  Start by hand: bash scripts/runtime/manage-stack.sh start"
  echo "RESULT=OK"; finish 0
fi

# install
[ -f "$MS" ] || { echo "RESULT=FAIL $MS not found (run from the RunShore folder)"; finish 1; }
[ -x "$MS" ] || run chmod 755 "$MS"
if ! id "$U" >/dev/null 2>&1; then O=$(stat -c %U "$REPO"); echo "  user '$U' does not exist here -> using the folder owner '$O'"; U="$O"; fi
[ "$U" = root ] && { echo "RESULT=FAIL refusing to run RunShore as root; run this as your normal user"; finish 1; }
run id "$U"
NEW=$(cat <<UNIT_EOF
[Unit]
Description=RunShore application stack (Node proxy :9999, Vite UI :5173, Go backend :8080)
After=network-online.target k3s.service
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
User=$U
WorkingDirectory=$REPO/scripts/runtime
ExecStart=/bin/bash -lc '$MS start'
ExecStop=/bin/bash -lc '$MS stop'
TimeoutStartSec=300

[Install]
WantedBy=multi-user.target
UNIT_EOF
)
if [ -f "$UNIT" ] && [ "$(cat "$UNIT")" = "$NEW" ]; then
  echo "  unit already in place and identical -> no change (idempotent)"
else
  [ -f "$UNIT" ] && run cp -p "$UNIT" "$REPO/logs/backups/$UNIT_NAME.bak-$TS"
  echo "+ write $UNIT"; printf '%s\n' "$NEW" > "$UNIT"
  run systemctl daemon-reload
fi
echo "  --- $UNIT ---"; sed 's/^/    /' "$UNIT"
run systemctl enable $UNIT_NAME
if [ "$START" = no ]; then echo "  --no-start: RunShore starts at the next boot"
elif systemctl is-active --quiet $UNIT_NAME; then echo "  service already active -> not restarted"
else
  echo "  note: this restarts any RunShore copy started by hand, now under systemd"
  run systemctl start $UNIT_NAME
  echo "  waiting for the UI (up to 150 s; Vite is slow on its first start)"
  for i in $(seq 1 30); do c=$(code); [ "$c" = 200 ] && break; sleep 5; done
  echo "  UI http://127.0.0.1:5173/ -> HTTP $c (after $((i*5)) s)"
fi
echo "  enabled: $(systemctl is-enabled $UNIT_NAME)   active: $(systemctl is-active $UNIT_NAME)"
listeners
if [ "$(systemctl is-enabled $UNIT_NAME)" != enabled ]; then echo "RESULT=FAIL not enabled"; finish 1
elif [ "$START" = yes ] && ! systemctl is-active --quiet $UNIT_NAME; then
  echo "  --- last journal lines ---"; journalctl -u $UNIT_NAME -n 25 --no-pager 2>&1 | sed 's/^/    /'
  echo "RESULT=FAIL enabled but did not start"; finish 1
fi
echo "RESULT=OK"; finish 0
