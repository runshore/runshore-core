#!/usr/bin/env bash
# RunShore RAG M2.5: verify Lima guest-loopback -> macOS localhost forwarding.
# WHERE TO RUN: macOS host. A short-lived HTTP probe process is started inside
# the selected Lima guest and stopped by this script. No Kubernetes resources
# or repository source files are changed; the script and report are retained.
set -Eeuo pipefail

REPO="${RUNSHORE_REPO:-$HOME/runshore-v2-containerd}"
LIMA="${LIMA_INSTANCE:-runshore-linux}"
SCRIPT_NAME="rag-m2-10-lima-portforward-probe.sh"
LOGDIR="$REPO/logs/rag"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOG="$LOGDIR/$SCRIPT_NAME-$STAMP.log"
PROBE_PID=""
PROBE_PORT=""
TOKEN="$(/usr/bin/uuidgen 2>/dev/null | tr '[:upper:]' '[:lower:]' || printf 'rsprobe-%s' "$STAMP")"

say() { printf '\n========== %s ==========\n' "$*" | tee -a "$LOG"; }
run() {
  printf '$' | tee -a "$LOG" >/dev/null
  printf ' %q' "$@" | tee -a "$LOG" >/dev/null
  printf '\n' | tee -a "$LOG" >/dev/null
  "$@" 2>&1 | tee -a "$LOG"
}

[ -d "$REPO/.git" ] || { echo "ERROR: repository not found: $REPO"; exit 1; }
[ "$(git -C "$REPO" branch --show-current)" = "work/containerd-runtime" ] || {
  echo "ERROR: expected branch work/containerd-runtime; nothing changed."; exit 1;
}

printf '%s\n' \
  "RunShore RAG — Lima localhost port-forward probe" \
  "Run on: Mac. Repository: $REPO. Lima instance: $LIMA." \
  "Starts and stops only a temporary HTTP probe process inside the Lima guest." \
  "No Kubernetes commands, deployment changes, repo source edits or commits." \
  "(Type y and Enter. Do not paste other commands while this waits.)"
read -r answer
[ "$answer" = y ] || { echo "Cancelled; no files or services changed."; exit 1; }

mkdir -p "$LOGDIR" "$REPO/tools"
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
printf '$ mkdir -p %q %q\n' "$LOGDIR" "$REPO/tools" | tee "$LOG"
printf '$ cp -p %q %q\n' "$SELF" "$REPO/tools/$SCRIPT_NAME" | tee -a "$LOG"
cp -p "$SELF" "$REPO/tools/$SCRIPT_NAME"

cleanup() {
  local rc=$?
  if [ -n "$PROBE_PID" ]; then
    printf '$ limactl shell %q -- kill %q\n' "$LIMA" "$PROBE_PID" | tee -a "$LOG"
    limactl shell "$LIMA" -- kill "$PROBE_PID" >/dev/null 2>&1 || true
    PROBE_PID=""
  fi
  if [ -n "$PROBE_PORT" ]; then
    sleep 1
    printf '$ lsof -nP -iTCP:%q -sTCP:LISTEN\n' "$PROBE_PORT" | tee -a "$LOG"
    if lsof -nP -iTCP:"$PROBE_PORT" -sTCP:LISTEN 2>&1 | tee -a "$LOG" | grep -q .; then
      echo "[INFO] Port $PROBE_PORT still has a listener; not terminating an unknown process." | tee -a "$LOG"
    else
      echo "[OK] No Mac listener remains on the probe port." | tee -a "$LOG"
    fi
  fi
  echo "Report: $LOG" | tee -a "$LOG"
  if command -v pbcopy >/dev/null 2>&1; then
    echo '$ pbcopy < report' | tee -a "$LOG"
    pbcopy < "$LOG"
  fi
  exit "$rc"
}
trap cleanup EXIT INT TERM

say "REPOSITORY AND LIMA VERSION"
run git -C "$REPO" log -1 --format='%h %s'
run limactl --version
run limactl list

say "LIMA SSH CONFIGURATION PATH AND PORT-FORWARD SETTINGS"
printf "$ %s\n" "limactl list --format '{{.SSHConfigFile}}' $LIMA" | tee -a "$LOG"
SSHCFG="$(limactl list --format '{{.SSHConfigFile}}' "$LIMA" 2>/dev/null || true)"
echo "SSH config path: ${SSHCFG:-not reported}" | tee -a "$LOG"
if [ -n "$SSHCFG" ] && [ -f "$SSHCFG" ]; then
  LIMA_DIR="$(dirname "$SSHCFG")"
  YAML="$LIMA_DIR/lima.yaml"
  if [ -f "$YAML" ]; then
    printf '$ awk (display portForwards/networks/plain only) %q\n' "$YAML" | tee -a "$LOG"
    awk '
      /^[[:space:]]*(portForwards|networks|plain):[[:space:]]*/ {show=1; print; next}
      show && /^[^[:space:]#][^:]*:[[:space:]]*/ {show=0}
      show {print}
    ' "$YAML" | tee -a "$LOG"
  else
    echo "Instance lima.yaml not found at expected path: $YAML" | tee -a "$LOG"
  fi
else
  echo "Could not resolve Lima SSH config path from limactl list." | tee -a "$LOG"
fi

say "SELECT A FREE PORT ON BOTH HOST AND GUEST"
for p in $(seq 18200 18249); do
  printf '$ lsof -nP -iTCP:%s -sTCP:LISTEN\n' "$p" | tee -a "$LOG"
  if lsof -nP -iTCP:"$p" -sTCP:LISTEN >/dev/null 2>&1; then continue; fi
  printf '$ limactl shell %s -- bash -lc %q\n' "$LIMA" "! ss -H -ltn 'sport = :$p' | grep -q ." | tee -a "$LOG"
  if limactl shell "$LIMA" -- bash -lc "! ss -H -ltn 'sport = :$p' | grep -q ." >/dev/null 2>&1; then
    PROBE_PORT="$p"; break
  fi
done
[ -n "$PROBE_PORT" ] || { echo "ERROR: no free matching TCP port in 18200-18249." | tee -a "$LOG"; exit 2; }
echo "Selected TCP port: $PROBE_PORT (free on Mac and guest)." | tee -a "$LOG"

say "START TEMPORARY GUEST-LOOPBACK HTTP SERVER"
echo "The child binds only guest 127.0.0.1; its PID is captured for precise cleanup." | tee -a "$LOG"
printf '$ limactl shell %s -- python3 - %s [temporary server script on stdin]\n' "$LIMA" "$PROBE_PORT" | tee -a "$LOG"
REMOTE_OUTPUT="$(limactl shell "$LIMA" -- python3 - "$PROBE_PORT" "$TOKEN" <<'PY'
import http.server, subprocess, sys, time, urllib.request
port, token = int(sys.argv[1]), sys.argv[2]
code = r'''import http.server, sys
port, token = int(sys.argv[1]), sys.argv[2]
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = (token + "\\n").encode()
        self.send_response(200); self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)
    def log_message(self, *args): pass
http.server.HTTPServer(("127.0.0.1", port), H).serve_forever()
'''
p = subprocess.Popen([sys.executable, "-u", "-c", code, str(port), token],
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                     stderr=subprocess.DEVNULL, start_new_session=True)
for _ in range(50):
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=0.5) as r:
            if r.status == 200 and r.read().decode().strip() == token:
                print(f"PROBE_PID={p.pid} PROBE_PORT={port} GUEST_LOCAL=PASS")
                sys.exit(0)
    except Exception:
        time.sleep(0.1)
p.terminate()
print("ERROR: temporary guest server failed its own localhost health check")
sys.exit(3)
PY
)" || { echo "$REMOTE_OUTPUT" | tee -a "$LOG"; exit 3; }
echo "$REMOTE_OUTPUT" | tee -a "$LOG"
PROBE_PID="$(printf '%s' "$REMOTE_OUTPUT" | sed -n 's/.*PROBE_PID=\([0-9][0-9]*\).*/\1/p')"
[ -n "$PROBE_PID" ] || { echo "ERROR: guest probe PID was not returned; manual inspection required." | tee -a "$LOG"; exit 3; }

say "TEST LIMA GUEST-TO-MAC AUTOMATIC LOCALHOST FORWARDING"
printf '$ curl -fsS --connect-timeout 1 --max-time 2 http://127.0.0.1:%s/ (up to 20 attempts)\n' "$PROBE_PORT" | tee -a "$LOG"
HOST_OK=0
for i in $(seq 1 20); do
  BODY="$(curl -fsS --connect-timeout 1 --max-time 2 "http://127.0.0.1:$PROBE_PORT/" 2>/dev/null || true)"
  if [ "$BODY" = "$TOKEN" ]; then HOST_OK=1; break; fi
  sleep 1
done
if [ "$HOST_OK" = 1 ]; then
  echo "[PASS] Mac localhost received the exact response from the guest-loopback server." | tee -a "$LOG"
else
  echo "[FAIL] Mac localhost did not receive the guest-loopback response within 20 seconds." | tee -a "$LOG"
  echo "Mac listener state:" | tee -a "$LOG"
  printf '$ lsof -nP -iTCP:%s -sTCP:LISTEN\n' "$PROBE_PORT" | tee -a "$LOG"
  lsof -nP -iTCP:"$PROBE_PORT" -sTCP:LISTEN 2>&1 | tee -a "$LOG" || true
  echo "Guest listener state:" | tee -a "$LOG"
  printf '$ limactl shell %s -- ss -ltnp sport = :%s\n' "$LIMA" "$PROBE_PORT" | tee -a "$LOG"
  limactl shell "$LIMA" -- ss -ltnp "sport = :$PROBE_PORT" 2>&1 | tee -a "$LOG" || true
fi

say "RESULT"
if [ "$HOST_OK" = 1 ]; then
  echo "LIMA_GUEST_LOOPBACK_TO_MAC_LOCALHOST=PASS" | tee -a "$LOG"
  echo "The Lima guest-loopback -> Mac-localhost path is working for this probe." | tee -a "$LOG"
else
  echo "LIMA_GUEST_LOOPBACK_TO_MAC_LOCALHOST=FAIL" | tee -a "$LOG"
  echo "Inspect Lima port-forward settings/version before changing the measurement script." | tee -a "$LOG"
fi
