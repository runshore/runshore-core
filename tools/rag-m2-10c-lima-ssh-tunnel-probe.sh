#!/usr/bin/env bash
# RunShore RAG M2.5 — independently test host-to-guest SSH local forwarding.
# WHERE TO RUN: macOS host. Uses the existing runshore-linux Lima instance.
# READ-ONLY: starts a temporary HTTP server in guest /tmp and a temporary SSH
# tunnel on the Mac; cleans up only the PIDs it started. No Kubernetes calls.
set -Eeuo pipefail

REPO="${RUNSHORE_REPO:-$HOME/runshore-v2-containerd}"
LIMA="${LIMA_INSTANCE:-runshore-linux}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOGDIR="$REPO/logs/rag"
LOG="$LOGDIR/rag-m2-10c-lima-ssh-tunnel-probe-$STAMP.log"
GUEST_SCRIPT="/tmp/runshore-rag-ssh-probe-$STAMP.py"
GUEST_LOG="/tmp/runshore-rag-ssh-probe-$STAMP.log"
GUEST_PIDFILE="/tmp/runshore-rag-ssh-probe-$STAMP.pid"
SSH_LOG="$LOGDIR/rag-m2-10c-ssh-tunnel-$STAMP.log"
SSH_PID=""
GUEST_PID=""
HOST_PORT=""
GUEST_PORT=""
TOKEN="runshore-rag-ssh-probe-$STAMP"
SSH_CONFIG=""
SSH_HOST="lima-$LIMA"
RESULT="NOT_RUN"

mkdir -p "$LOGDIR" "$REPO/tools"
exec > >(tee "$LOG") 2>&1

say() { printf '\n========== %s ==========\n' "$*"; }
run() { printf '$'; printf ' %q' "$@"; printf '\n'; "$@"; }

cleanup() {
  local rc=$?
  set +e
  if [[ -n "$SSH_PID" ]]; then
    printf '$ kill %s  # temporary Mac SSH tunnel\n' "$SSH_PID"
    kill "$SSH_PID" 2>/dev/null
    wait "$SSH_PID" 2>/dev/null
  fi
  if [[ -n "$GUEST_PID" ]]; then
    printf '$ limactl shell %s -- kill %s  # temporary guest HTTP server\n' "$LIMA" "$GUEST_PID"
    limactl shell "$LIMA" -- kill "$GUEST_PID" >/dev/null 2>&1
  fi
  if [[ -n "$GUEST_SCRIPT" ]]; then
    limactl shell "$LIMA" -- rm -f "$GUEST_SCRIPT" "$GUEST_LOG" "$GUEST_PIDFILE" >/dev/null 2>&1
  fi
  if [[ -n "$SSH_PID" ]]; then
    if kill -0 "$SSH_PID" 2>/dev/null; then
      echo '[WARN] SSH tunnel process still exists; inspect its PID before removing it.'
    else
      echo '[OK] Temporary SSH tunnel stopped.'
    fi
  fi
  if [[ -n "$GUEST_PID" ]]; then echo '[OK] Temporary guest HTTP server cleanup requested.'; fi
  echo "SSH_TUNNEL_PROBE=$RESULT"
  echo "Report: $LOG"
  if command -v pbcopy >/dev/null 2>&1; then pbcopy < "$LOG"; echo '$ pbcopy < report'; fi
  exit "$rc"
}
trap cleanup EXIT INT TERM

say 'SAFETY CONFIRMATION'
echo 'This test starts one temporary localhost HTTP server in Lima and one SSH tunnel on the Mac.'
echo 'It does not use Kubernetes, deploy TEI, change Lima configuration, or stop existing services.'
echo '(Type y and Enter. Do not paste other commands while this waits.)'
read -r answer
[[ "$answer" == y ]] || { echo 'Cancelled; no test processes started.'; exit 0; }

say 'PRE-FLIGHT — REPOSITORY AND LIMA'
[[ -d "$REPO/.git" ]] || { echo "ERROR: repository not found: $REPO"; exit 1; }
run git -C "$REPO" log -1 --format='%h %s'
run limactl --version
run limactl list
STATUS="$(limactl list --format '{{.Status}}' "$LIMA" 2>/dev/null | tail -1)"
[[ "$STATUS" == Running ]] || { echo "ERROR: Lima instance $LIMA is not Running (status: ${STATUS:-unknown})."; exit 1; }
SSH_CONFIG="$(limactl list --format '{{.SSHConfigFile}}' "$LIMA" | tail -1)"
[[ -r "$SSH_CONFIG" ]] || { echo "ERROR: SSH config not readable: $SSH_CONFIG"; exit 1; }
printf '$ ssh -F %q -G %q | awk (safe connection fields only)\n' "$SSH_CONFIG" "$SSH_HOST"
ssh -F "$SSH_CONFIG" -G "$SSH_HOST" | awk '/^(hostname|user|port|stricthostkeychecking) / {print}'

say 'SAVE THIS SCRIPT IN THE REPOSITORY'
SELF_SOURCE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
SELF_DEST="$REPO/tools/$(basename "$SELF_SOURCE")"
if [[ -e "$SELF_DEST" ]]; then
  if ! cmp -s "$SELF_SOURCE" "$SELF_DEST"; then echo "ERROR: existing tool differs; refusing to overwrite: $SELF_DEST"; exit 1; fi
  echo "[OK] Existing repository copy is identical: $SELF_DEST"
else
  printf '$ cp -p %q %q\n' "$SELF_SOURCE" "$SELF_DEST"
  cp -p "$SELF_SOURCE" "$SELF_DEST"
fi

say 'SELECT DISTINCT FREE HOST AND GUEST PORTS'
for hp in $(seq 18220 18239); do
  if lsof -nP -iTCP:"$hp" -sTCP:LISTEN >/dev/null 2>&1; then continue; fi
  for gp in $(seq 18320 18339); do
    if limactl shell "$LIMA" -- bash -lc "! ss -H -ltn 'sport = :$gp' | grep -q ." >/dev/null 2>&1; then
      HOST_PORT="$hp"; GUEST_PORT="$gp"; break 2
    fi
  done
done
[[ -n "$HOST_PORT" && -n "$GUEST_PORT" ]] || { echo 'ERROR: no free host/guest port pair found.'; exit 1; }
echo "Selected Mac tunnel port: $HOST_PORT; Lima guest server port: $GUEST_PORT"

say 'START TEMPORARY HTTP SERVER ON GUEST LOOPBACK'
limactl shell "$LIMA" -- bash -s -- "$GUEST_PORT" "$TOKEN" "$GUEST_SCRIPT" "$GUEST_LOG" "$GUEST_PIDFILE" <<'GUESTEOF'
set -Eeuo pipefail
port="$1" token="$2" script="$3" log="$4" pidfile="$5"
cat > "$script" <<'PYEOF'
from http.server import BaseHTTPRequestHandler, HTTPServer
import sys
port = int(sys.argv[1])
token = sys.argv[2]
class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        body = (token + "\n").encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *args):
        pass
HTTPServer(("127.0.0.1", port), Handler).serve_forever()
PYEOF
nohup python3 "$script" "$port" "$token" > "$log" 2>&1 < /dev/null &
echo $! > "$pidfile"
printf 'GUEST_PID=%s GUEST_PORT=%s\n' "$(cat "$pidfile")" "$port"
GUESTEOF
GUEST_PID="$(limactl shell "$LIMA" -- cat "$GUEST_PIDFILE" | tr -d '\r\n')"
[[ "$GUEST_PID" =~ ^[0-9]+$ ]] || { echo 'ERROR: could not capture guest server PID.'; exit 1; }
GUEST_LOCAL=""
for _ in $(seq 1 10); do
  GUEST_LOCAL="$(limactl shell "$LIMA" -- curl -fsS --max-time 2 "http://127.0.0.1:$GUEST_PORT/" 2>/dev/null || true)"
  [[ "${GUEST_LOCAL//$'\n'/}" == "$TOKEN" ]] && break
  sleep 1
done
[[ "${GUEST_LOCAL//$'\n'/}" == "$TOKEN" ]] || { echo '[FAIL] Guest-local HTTP health check failed.'; RESULT=GUEST_LOCAL_FAIL; exit 1; }
echo '[OK] Guest-local HTTP health check passed.'

say 'START EXPLICIT MAC SSH LOCAL-FORWARD TUNNEL'
printf '$ ssh -F %q -o BatchMode=yes -o ExitOnForwardFailure=yes -N -L 127.0.0.1:%s:127.0.0.1:%s %q\n' "$SSH_CONFIG" "$HOST_PORT" "$GUEST_PORT" "$SSH_HOST"
ssh -F "$SSH_CONFIG" -o BatchMode=yes -o ExitOnForwardFailure=yes -o ServerAliveInterval=10 -o ServerAliveCountMax=2 \
  -N -L "127.0.0.1:$HOST_PORT:127.0.0.1:$GUEST_PORT" "$SSH_HOST" > "$SSH_LOG" 2>&1 &
SSH_PID=$!
sleep 2
kill -0 "$SSH_PID" 2>/dev/null || { echo '[FAIL] SSH tunnel exited during startup.'; sed -n '1,80p' "$SSH_LOG"; RESULT=SSH_TUNNEL_START_FAIL; exit 1; }

say 'TEST MAC TO LIMA GUEST VIA SSH TUNNEL'
HOST_REPLY=""
for _ in $(seq 1 10); do
  HOST_REPLY="$(curl -fsS --connect-timeout 1 --max-time 2 "http://127.0.0.1:$HOST_PORT/" 2>/dev/null || true)"
  [[ "${HOST_REPLY//$'\n'/}" == "$TOKEN" ]] && break
  sleep 1
done
if [[ "${HOST_REPLY//$'\n'/}" == "$TOKEN" ]]; then
  echo '[PASS] Mac localhost reached the guest-loopback HTTP server through the explicit SSH tunnel.'
  RESULT=PASS
else
  echo '[FAIL] Explicit SSH tunnel did not return the expected guest response.'
  echo 'SSH tunnel log (first 80 lines):'
  sed -n '1,80p' "$SSH_LOG" 2>/dev/null || true
  RESULT=SSH_TUNNEL_FAIL
  exit 1
fi
