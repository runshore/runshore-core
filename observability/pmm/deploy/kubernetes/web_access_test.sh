#!/usr/bin/env bash
# observability/pmm/deploy/kubernetes/web_access_test.sh  (dbplat-pmm-same-tunnel)
# Tests web_access.sh with a fake kubectl on a spare port (default 28443), so a
# real PMM tunnel on 18443 is never touched.   bash web_access_test.sh <repo>
set -u
ROOT="$(cd "${1:-.}" && pwd)"
PORT="${TEST_PORT:-28443}"
W="$ROOT/observability/pmm/deploy/kubernetes/web_access.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/pmmweb.XXXXXX")"
mkdir -p "$TMP/bin" "$TMP/state"
cat > "$TMP/bin/kubectl" <<'PY'
#!/usr/bin/env python3
import sys, http.server, socketserver
a = sys.argv[1:]
if "port-forward" in a:
    port = int([x for x in a if ":" in x and x[0].isdigit()][0].split(":")[0])
    class H(http.server.BaseHTTPRequestHandler):
        def do_GET(self): self.send_response(200); self.end_headers()
        def log_message(self, *x): pass
    socketserver.TCPServer.allow_reuse_address = True
    with socketserver.TCPServer(("127.0.0.1", port), H) as s: s.serve_forever()
elif "current-context" in a: print("minikube")
PY
chmod +x "$TMP/bin/kubectl"
export PATH="$TMP/bin:$PATH" KUBE_CONTEXT=minikube PMM_LOCAL_PORT="$PORT" \
       PMM_WEB_URL="http://127.0.0.1:$PORT/" PMM_WEB_ACCESS_STATE_DIR="$TMP/state" \
       KEEP_FORWARDING_CHECK_EVERY=600
PIDF="$TMP/state/web-access.pid"
pass=0; fail=0; out=""
ok() { if eval "$2"; then echo "  [PASS] $1"; pass=$((pass+1)); else echo "  [FAIL] $1"; printf '%s\n' "$out" | sed 's/^/       | /' | head -6; fail=$((fail+1)); fi; }
gone() { ! ps -p "$1" -o stat= 2>/dev/null | grep -qv Z; }
listeners() { lsof -nP -t -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null | sort -u; }
mine() { pgrep -f "$TMP/" 2>/dev/null; pgrep -f "keep_forwarding.sh kubectl --context minikube -n pmm port-forward svc/monitoring-service $PORT:" 2>/dev/null; pgrep -f "[h]ttp.server $PORT" 2>/dev/null; }
cleanup() { local p; for p in $(mine); do [ "$p" != $$ ] && kill "$p" 2>/dev/null; done; sleep 1; rm -f "$PIDF"; }
trap 'cleanup; rm -rf "$TMP"' EXIT
if [ -n "$(listeners)" ]; then echo "  [SKIP] port $PORT busy -- run with TEST_PORT=<free port>"; exit 0; fi

echo "1) a tunnel opened outside DEPLOY (tools/pmm_start.sh) holds the port"
nohup kubectl --context=minikube -n pmm port-forward svc/monitoring-service "$PORT:443" >/dev/null 2>&1 & old=$!; sleep 1
out="$(bash "$W" start 2>&1)"; rc=$?
ok "start succeeds" "[ $rc = 0 ]"
ok "says it replaces it" "grep -q 'replacing it' <<<\"\$out\""
ok "old tunnel stopped" "gone $old"
new="$(cat "$PIDF" 2>/dev/null)"
ok "new one restarts itself" "ps -p '$new' -o command= | grep -q keep_forwarding.sh"
ok "page answers" "curl -s -o /dev/null http://127.0.0.1:$PORT/"
echo "2) start again"
out="$(bash "$W" start 2>&1)"
ok "already running, kept" "grep -q 'already running' <<<\"\$out\" && [ \"\$(cat $PIDF)\" = '$new' ]"
echo "3) record of the running one lost"
rm -f "$PIDF"
out="$(bash "$W" start 2>&1)"; rc=$?
ok "start succeeds" "[ $rc = 0 ]"
ok "old self-restarting one stopped (no two fighting)" "gone $new"
sleep 4; ok "exactly one tunnel after 4 s" "[ \$(listeners | wc -l | tr -d ' ') = 1 ]"
echo "4) stop"
bash "$W" stop >/dev/null 2>&1; sleep 4
ok "port free" "[ -z \"\$(listeners)\" ]"
echo "5) an unrelated program on the port"
nohup python3 -m http.server "$PORT" --bind 127.0.0.1 >/dev/null 2>&1 & other=$!; sleep 1
out="$(bash "$W" start 2>&1)"; rc=$?
ok "refuses" "[ $rc = 1 ] && grep -q 'Refusing to terminate' <<<\"\$out\""
ok "unrelated program untouched" "kill -0 $other"
out="$(bash "$W" stop 2>&1)"; ok "stop leaves it alone too" "kill -0 $other"
echo "  == $pass passed, $fail failed =="
[ "$fail" = 0 ]
