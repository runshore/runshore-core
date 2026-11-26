#!/usr/bin/env bash
# platform/lib/diagnostics_evidence_test.sh  (dbplat-diagnostics-evidence)
# Tests that DIAGNOSTICS saves what it collected as evidence for Ask AI: a copy of the gateway on
# a free port (the real one on 9999 is not touched) with a stand-in kubectl that returns pods,
# logs with a password and a connection string, and events. Checks the file, the masking, the
# response, and the folder Ask AI reads.
#   bash platform/lib/diagnostics_evidence_test.sh <repo>
set -u
REPO="$(cd "${1:-.}" && pwd)"
NM="${NODE_MODULES_FROM:-$REPO/ui/frontend/node_modules}"
PORT="${TEST_PORT:-$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')}"
B="$(mktemp -d "${TMPDIR:-/tmp}/dgev.XXXXXX")"; PID=""
cleanup() { [ -n "$PID" ] && kill "$PID" 2>/dev/null; rm -rf "$B"; }; trap cleanup EXIT
FE="$B/ui/frontend"; mkdir -p "$FE/src/server" "$FE/public" "$B/shared/config" "$B/bin"
sed "s/^const PORT = 9999;$/const PORT = ${PORT};/" "$REPO/ui/frontend/src/server/proxy.js" > "$FE/src/server/proxy.js"
cp "$REPO/ui/frontend/package.json" "$FE/"; ln -s "$NM" "$FE/node_modules"
echo '{"kubernetes": {"platform_type": "kubeadm", "kube_context": "minikube"}}' > "$B/shared/config/scopes.json"
cat > "$B/bin/kubectl" <<'K'
#!/usr/bin/env bash
a=" $* "
case "$a" in
  *" config "*) echo minikube ;;
  *" get pods "*"-o json"*) echo '{"items":[{"metadata":{"name":"mongodb-psmdb-db-rs0-0"}}]}' ;;
  *" logs "*"--previous"*) echo "2026-11-03T13:20:00Z auth error: password=S3cr3t-not-real uri mongodb://clusterAdmin:S3cr3t-not-real@db:27017" ;;
  *" logs "*) echo "2026-11-03T13:28:30Z replset initialized" ;;
  *" get events "*) echo "Warning Unhealthy pod/mongodb-psmdb-db-rs0-0 Liveness probe failed" ;;
  *) echo "ok: $*" ;;
esac
K
chmod +x "$B/bin/kubectl"
pass=0; fail=0; out=""
ok() { if eval "$2"; then echo "  [PASS] $1"; pass=$((pass+1)); else echo "  [FAIL] $1"; printf '%s\n' "$out" | head -5 | sed 's/^/     | /'; fail=$((fail+1)); fi; }
(cd "$FE" && PATH="$B/bin:$PATH" exec node src/server/proxy.js > "$B/gw.log" 2>&1) & PID=$!
for _ in $(seq 1 50); do curl -s -o /dev/null "http://127.0.0.1:$PORT/health" && break; sleep 0.2; done
echo "1) DIAGNOSTICS for MongoDB (stand-in kubectl)"
out="$(curl -s -X POST -H 'content-type: application/json' -d '{"action":"DIAGNOSTICS","scope":"kubernetes","database":"MONGODB"}' "http://127.0.0.1:$PORT/api/execute")"
F="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("evidence") or "")' "$out" 2>/dev/null)"
ok "response names the saved evidence file" "[ -n '$F' ] && grep -q 'Saved as evidence for Ask AI' <<<\"\$out\""
ok "saved under runtime/evidence/diagnostics/kubernetes/ as diagnostics-mongodb-<time>.txt" "[[ '$F' =~ ^runtime/evidence/diagnostics/kubernetes/diagnostics-mongodb-[0-9]{8}_[0-9]{6}\\.txt$ ]] && [ -f '$B/$F' ]"
ok "it holds the capture time, the pods, the previous container logs and the events" "grep -q '^# captured:' '$B/$F' && grep -q 'mongodb-psmdb-db-rs0-0' '$B/$F' && grep -q 'PREVIOUS CONTAINER LOGS' '$B/$F' && grep -q 'Liveness probe failed' '$B/$F'"
ok "the password and the connection-string login are masked" "! grep -q 'S3cr3t-not-real' '$B/$F' && grep -q 'mongodb://\\*\\*\\*\\*@' '$B/$F'"
ok "the file is two levels below runtime/evidence (Ask AI lists 4)" "[ \$(tr -cd / <<<\"\${F#runtime/evidence/}\" | wc -c) -le 4 ]"
echo "2) the window output is unchanged apart from the saved line"
ok "the output still holds the kubectl sections" "grep -q 'POD DESCRIPTION' <<<\"\$out\" && grep -q 'CURRENT LOGS' <<<\"\$out\""
echo "  == $pass passed, $fail failed =="
[ "$fail" = 0 ]
