#!/usr/bin/env bash
# RunShore RAG M2.5 — diagnose why the explicit Lima SSH tunnel exited.
# WHERE TO RUN: macOS host. Uses only the existing runshore-linux Lima instance.
# Starts one temporary HTTP server in guest /tmp; makes a read-only SSH test,
# then (only if SSH works) starts one temporary localhost tunnel. No Kubernetes
# calls, Lima config edits, or existing service/process termination.
set -Eeuo pipefail

REPO="${RUNSHORE_REPO:-$HOME/runshore-v2-containerd}"
LIMA="${LIMA_INSTANCE:-runshore-linux}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOGDIR="$REPO/logs/rag"
LOG="$LOGDIR/rag-m2-10d-lima-ssh-diagnostics-$STAMP.log"
GUEST_SCRIPT="/tmp/runshore-rag-ssh-diag-$STAMP.py"
GUEST_LOG="/tmp/runshore-rag-ssh-diag-$STAMP.log"
GUEST_PIDFILE="/tmp/runshore-rag-ssh-diag-$STAMP.pid"
SSH_EXEC_LOG="$LOGDIR/rag-m2-10d-ssh-exec-$STAMP.log"
SSH_TUNNEL_LOG="$LOGDIR/rag-m2-10d-ssh-tunnel-$STAMP.log"
SSH_PID=""; GUEST_PID=""; HOST_PORT=""; GUEST_PORT=""; SSH_CONFIG=""
SSH_HOST="lima-$LIMA"; RESULT="NOT_RUN"
mkdir -p "$LOGDIR" "$REPO/tools"
exec > >(tee "$LOG") 2>&1

say() { printf '\n========== %s ==========\n' "$*"; }
run() { printf '$'; printf ' %q' "$@"; printf '\n'; "$@"; }
show_ssh_errors() {
  local f="$1"
  if [[ -s "$f" ]]; then
    grep -Ei 'connecting to|connection established|authenticating to|offering public key|server accepts key|authenticated to|host key|permission denied|connection refused|connection timed out|administratively prohibited|could not resolve|bad configuration|identity file|known_hosts|channel [0-9]+:|mux_|bind:|forwarding failed|exit status|no such file|load key' "$f" | tail -50 || tail -30 "$f"
  else
    echo "[INFO] SSH diagnostic log is empty: $f"
  fi
}
cleanup() {
  local rc=$?
  set +e
  if [[ -n "$SSH_PID" ]] && kill -0 "$SSH_PID" 2>/dev/null; then
    printf '$ kill %s  # this probe’s SSH process only\n' "$SSH_PID"
    kill "$SSH_PID" 2>/dev/null
    wait "$SSH_PID" 2>/dev/null
  fi
  if [[ -n "$GUEST_PID" ]]; then
    printf '$ limactl shell %s -- kill %s  # this probe’s HTTP server only\n' "$LIMA" "$GUEST_PID"
    limactl shell "$LIMA" -- kill "$GUEST_PID" >/dev/null 2>&1
  fi
  limactl shell "$LIMA" -- rm -f "$GUEST_SCRIPT" "$GUEST_LOG" "$GUEST_PIDFILE" >/dev/null 2>&1
  if [[ -n "$HOST_PORT" ]]; then
    if lsof -nP -iTCP:"$HOST_PORT" -sTCP:LISTEN >/dev/null 2>&1; then
      echo "[WARN] A listener remains on host port $HOST_PORT; it was not killed. Inspect it manually."
    else
      echo "[OK] Probe host port $HOST_PORT has no listener."
    fi
  fi
  echo "SSH_DIAGNOSTIC_RESULT=$RESULT"
  echo "Report: $LOG"
  if command -v pbcopy >/dev/null 2>&1; then pbcopy < "$LOG"; echo '$ pbcopy < report'; fi
  exit "$rc"
}
trap cleanup EXIT INT TERM

say 'SAFETY CONFIRMATION'
echo 'This diagnostic tests SSH authentication and then one temporary localhost tunnel.'
echo 'It does not use Kubernetes, deploy TEI, edit Lima configuration, or stop existing services.'
echo '(Type y and Enter. Do not paste other commands while this waits.)'
read -r answer
[[ "$answer" == y ]] || { echo 'Cancelled; no test processes started.'; exit 0; }

say 'PRE-FLIGHT — REPOSITORY, LIMA AND GENERATED SSH CONFIG'
[[ -d "$REPO/.git" ]] || { echo "ERROR: repository not found: $REPO"; exit 1; }
run git -C "$REPO" log -1 --format='%h %s'
run limactl --version
run limactl list
[[ "$(limactl list --format '{{.Status}}' "$LIMA" 2>/dev/null | tail -1)" == Running ]] || { echo "ERROR: Lima instance $LIMA is not Running."; exit 1; }
SSH_CONFIG="$(limactl list --format '{{.SSHConfigFile}}' "$LIMA" | tail -1)"
[[ -r "$SSH_CONFIG" ]] || { echo "ERROR: SSH config not readable: $SSH_CONFIG"; exit 1; }
echo "SSH config: $SSH_CONFIG"
PREVIOUS_SSH_LOG="$(find "$LOGDIR" -maxdepth 1 -type f -name 'rag-m2-10c-ssh-tunnel-*.log' -print 2>/dev/null | sort | tail -1)"
if [[ -n "$PREVIOUS_SSH_LOG" ]]; then
  echo "Previous 10c tunnel stderr log: $PREVIOUS_SSH_LOG"
  if [[ -s "$PREVIOUS_SSH_LOG" ]]; then sed -n '1,100p' "$PREVIOUS_SSH_LOG"; else echo '[INFO] Previous SSH stderr log is empty.'; fi
else
  echo '[INFO] No separate SSH stderr log from the 10c probe was found.'
fi
printf '$ ssh -F %q -G %q | awk (connection and multiplexing fields only)\n' "$SSH_CONFIG" "$SSH_HOST"
ssh -F "$SSH_CONFIG" -G "$SSH_HOST" | awk '/^(hostname|user|port|stricthostkeychecking|identityfile|identitiesonly|proxycommand|proxyjump|controlmaster|controlpath|controlpersist|hostkeyalias|userknownhostsfile|requesttty|clearallforwardings) / {print}'
echo 'SSH config directives (non-secret fields only):'
awk 'tolower($1) ~ /^(host|hostname|user|port|identityfile|identitiesonly|proxycommand|proxyjump|controlmaster|controlpath|controlpersist|stricthostkeychecking|hostkeyalias|userknownhostsfile|requesttty|clearallforwardings)$/ {print}' "$SSH_CONFIG"

say 'SAVE THIS DIAGNOSTIC SCRIPT IN THE REPOSITORY'
SELF_SOURCE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
SELF_DEST="$REPO/tools/$(basename "$SELF_SOURCE")"
if [[ -e "$SELF_DEST" ]]; then
  if ! cmp -s "$SELF_SOURCE" "$SELF_DEST"; then echo "ERROR: existing tool differs; refusing to overwrite: $SELF_DEST"; exit 1; fi
  echo "[OK] Existing repository copy is identical: $SELF_DEST"
else
  run cp -p "$SELF_SOURCE" "$SELF_DEST"
fi

say 'SELECT DISTINCT FREE HOST AND GUEST PORTS'
for hp in $(seq 18260 18279); do
  lsof -nP -iTCP:"$hp" -sTCP:LISTEN >/dev/null 2>&1 && continue
  for gp in $(seq 18360 18379); do
    if limactl shell "$LIMA" -- bash -lc "! ss -H -ltn 'sport = :$gp' | grep -q ." >/dev/null 2>&1; then HOST_PORT="$hp"; GUEST_PORT="$gp"; break 2; fi
  done
done
[[ -n "$HOST_PORT" && -n "$GUEST_PORT" ]] || { echo 'ERROR: no free host/guest port pair found.'; exit 1; }
echo "Selected Mac tunnel port: $HOST_PORT; Lima guest server port: $GUEST_PORT"

say 'START TEMPORARY HTTP SERVER ON GUEST LOOPBACK'
limactl shell "$LIMA" -- bash -s -- "$GUEST_PORT" "$STAMP" "$GUEST_SCRIPT" "$GUEST_LOG" "$GUEST_PIDFILE" <<'GUESTEOF'
set -Eeuo pipefail
port="$1" token="runshore-rag-ssh-diag-$2" script="$3" log="$4" pidfile="$5"
cat > "$script" <<'PYEOF'
from http.server import BaseHTTPRequestHandler, HTTPServer
import sys
port, token = int(sys.argv[1]), sys.argv[2]
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        body = (token + "\n").encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *args): pass
HTTPServer(("127.0.0.1", port), H).serve_forever()
PYEOF
nohup python3 "$script" "$port" "$token" > "$log" 2>&1 < /dev/null &
echo $! > "$pidfile"
printf 'GUEST_PID=%s GUEST_PORT=%s\n' "$(cat "$pidfile")" "$port"
GUESTEOF
GUEST_PID="$(limactl shell "$LIMA" -- cat "$GUEST_PIDFILE" | tr -d '\r\n')"
[[ "$GUEST_PID" =~ ^[0-9]+$ ]] || { echo '[FAIL] Could not capture temporary guest PID.'; RESULT=GUEST_START_FAIL; exit 1; }
GUEST_LOCAL=""
for _ in $(seq 1 10); do
  GUEST_LOCAL="$(limactl shell "$LIMA" -- curl -fsS --max-time 2 "http://127.0.0.1:$GUEST_PORT/" 2>/dev/null || true)"
  [[ "${GUEST_LOCAL//$'\n'/}" == "runshore-rag-ssh-diag-$STAMP" ]] && break
  sleep 1
done
[[ "${GUEST_LOCAL//$'\n'/}" == "runshore-rag-ssh-diag-$STAMP" ]] || { echo '[FAIL] Guest-local health check failed.'; RESULT=GUEST_LOCAL_FAIL; exit 1; }
echo '[OK] Guest-local HTTP health check passed.'

say 'TEST SSH AUTHENTICATION WITHOUT MULTIPLEXING'
printf '$ ssh -vvv -F %q -o BatchMode=yes -o ControlMaster=no -o ControlPath=none -o ConnectTimeout=8 -T %q true\n' "$SSH_CONFIG" "$SSH_HOST"
if ssh -vvv -F "$SSH_CONFIG" -o BatchMode=yes -o ControlMaster=no -o ControlPath=none -o ControlPersist=no -o ConnectTimeout=8 -T "$SSH_HOST" true > "$SSH_EXEC_LOG" 2>&1; then
  echo '[PASS] SSH authentication and remote command succeeded without connection multiplexing.'
else
  echo '[FAIL] SSH authentication/remote command failed. Relevant diagnostics:'
  show_ssh_errors "$SSH_EXEC_LOG"
  RESULT=SSH_AUTH_FAIL
  exit 1
fi

say 'START EXPLICIT LOCAL SSH TUNNEL WITHOUT MULTIPLEXING'
printf '$ ssh -vvv -F %q -o BatchMode=yes -o ControlMaster=no -o ControlPath=none -N -L 127.0.0.1:%s:127.0.0.1:%s %q\n' "$SSH_CONFIG" "$HOST_PORT" "$GUEST_PORT" "$SSH_HOST"
ssh -vvv -F "$SSH_CONFIG" -o BatchMode=yes -o ControlMaster=no -o ControlPath=none -o ControlPersist=no -o ExitOnForwardFailure=yes -o ConnectTimeout=8 \
  -N -L "127.0.0.1:$HOST_PORT:127.0.0.1:$GUEST_PORT" "$SSH_HOST" > "$SSH_TUNNEL_LOG" 2>&1 &
SSH_PID=$!
TUNNEL_ALIVE=0
for _ in $(seq 1 10); do
  if kill -0 "$SSH_PID" 2>/dev/null; then TUNNEL_ALIVE=1; sleep 1; break; fi
  sleep 1
done
if [[ "$TUNNEL_ALIVE" != 1 ]] || ! kill -0 "$SSH_PID" 2>/dev/null; then
  echo '[FAIL] SSH tunnel exited during startup. Relevant diagnostics:'
  show_ssh_errors "$SSH_TUNNEL_LOG"
  RESULT=SSH_TUNNEL_START_FAIL
  exit 1
fi
HOST_REPLY=""
for _ in $(seq 1 10); do
  HOST_REPLY="$(curl -fsS --connect-timeout 1 --max-time 2 "http://127.0.0.1:$HOST_PORT/" 2>/dev/null || true)"
  [[ "${HOST_REPLY//$'\n'/}" == "runshore-rag-ssh-diag-$STAMP" ]] && break
  sleep 1
done
if [[ "${HOST_REPLY//$'\n'/}" == "runshore-rag-ssh-diag-$STAMP" ]]; then
  echo '[PASS] Mac localhost reached the guest-loopback server through SSH local forwarding.'
  RESULT=PASS
else
  echo '[FAIL] SSH process stayed up, but the forwarded HTTP response was incorrect/unavailable.'
  show_ssh_errors "$SSH_TUNNEL_LOG"
  RESULT=SSH_FORWARD_FAIL
  exit 1
fi
