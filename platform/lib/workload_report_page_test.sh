#!/usr/bin/env bash
# platform/lib/workload_report_page_test.sh  (dbplat-workload-report-page)
# Tests the Workload Report window: the gateway's /api/reports routes (run on a spare port from a
# copy -- the real gateway on 9999 is not touched), input checks, the page itself, the REPORT
# button (JSX parses), using a made-up report and stand-in build / assessment scripts.
#   bash platform/lib/workload_report_page_test.sh <repo>
set -u
REPO="$(cd "${1:-.}" && pwd)"
PORT="${TEST_PORT:-$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')}"   # a free port
NM="${NODE_MODULES_FROM:-$REPO/ui/frontend/node_modules}"   # the installed packages (express, @babel/parser)
B="$(mktemp -d "${TMPDIR:-/tmp}/wrpage.XXXXXX")"; PID=""
cleanup() { [ -n "$PID" ] && kill "$PID" 2>/dev/null; rm -rf "$B"; }; trap cleanup EXIT
FE="$B/ui/frontend"; RUN=20261103_133000
mkdir -p "$FE/src/server" "$FE/src/components" "$FE/public" "$B/shared/config" "$B/platform/lib" \
         "$B/runtime/evidence/reports/kubernetes/mysql/$RUN" "$B/runtime/evidence/workload/kubernetes/mysql/$RUN" \
         "$B/runtime/evidence/workload/kubernetes/mysql/20261103_120000" "$B/docs/demos/story/kubernetes/05-deploy-mysql"
sed "s/^const PORT = 9999;$/const PORT = ${PORT};/" "$REPO/ui/frontend/src/server/proxy.js" > "$FE/src/server/proxy.js"
cp "$REPO/ui/frontend/public/workload-report.html" "$FE/public/"
cp "$REPO/ui/frontend/package.json" "$FE/"; ln -s "$NM" "$FE/node_modules"
cp "$REPO/shared/config/scopes.json" "$B/shared/config/" 2>/dev/null || echo '{}' > "$B/shared/config/scopes.json"
printf 'import sys\nprint("[OK] stand-in", " ".join(sys.argv[1:]))\n' > "$B/platform/lib/workload_report.py"
cp "$B/platform/lib/workload_report.py" "$B/platform/lib/workload_assessment.py"
echo '{"database":"mysql"}' > "$B/runtime/evidence/workload/kubernetes/mysql/$RUN/run.json"
echo '{"database":"mysql"}' > "$B/runtime/evidence/workload/kubernetes/mysql/20261103_120000/run.json"
D="$B/runtime/evidence/reports/kubernetes/mysql/$RUN"
python3 - "$D" <<'PY'
import json, sys
d = sys.argv[1]
m = {"id": "tps", "category": "A", "label": "Transactions per second", "unit": "tx/s", "kind": "workload", "field": "ops_per_sec",
     "source": "sysbench", "method": "m", "available": True, "series": [[1793613000 + i * 10, 300.0] for i in range(30)],
     "stats": {"samples": 30, "avg": 300.0, "median": 300.0, "p95": 300.0, "min": 300.0, "max": 300.0, "first": 300.0, "last": 300.0}}
json.dump({"generated": 1793613700, "generated_at": "x", "assessment": {"database": "mysql", "database_name": "MySQL", "scope": "kubernetes", "run_id": "20261103_133000",
  "workload_tool": "sysbench", "period": {"from": 1793613000, "to": 1793613290, "from_at": "a", "to_at": "b", "duration_s": 290}},
  "evidence": {"run_json": "r", "samples": "s", "metric_map": "m", "results_ledger": "l", "sample_counts": {"workload": 30}},
  "workload": {"summary": {"samples": 30, "duration_s": 290, "ops_avg": 300.0, "ops_median": 300.0, "ops_low": 300.0, "ops_peak": 300.0}, "unit": "tx/s", "warmup_s": 60, "outages": [], "series": m["series"]},
  "metrics": [m], "tests": [], "tools": {}, "timeline": [], "limitations": [], "coverage": {}, "rules": "r"}, open(d + "/report.json", "w"))
json.dump({"status": "ok", "model": "m", "sections": [], "rejected": [], "report_sha256": "x"}, open(d + "/ai.json", "w"))
PY
printf 'not really a png' > "$B/docs/demos/story/kubernetes/05-deploy-mysql/01-pmm.png"
echo 'secret' > "$B/shared/config/secret.png"
pass=0; fail=0; out=""
ok() { if eval "$2"; then echo "  [PASS] $1"; pass=$((pass+1)); else echo "  [FAIL] $1"; printf '%s\n' "$out" | head -5 | sed 's/^/     | /'; fail=$((fail+1)); fi; }
U="http://127.0.0.1:$PORT"
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }

echo "1) the gateway copy starts (spare port $PORT; the real gateway is not touched)"
(cd "$FE" && exec node src/server/proxy.js > "$B/gw.log" 2>&1) & PID=$!
for _ in $(seq 1 50); do curl -s "$U/api/reports/list?scope=kubernetes" >/dev/null 2>&1 && break; sleep 0.2; done
out="$(cat "$B/gw.log")"; ok "listening" "curl -s '$U/api/reports/list?scope=kubernetes' | grep -q '\"ok\":true'"
echo "2) the routes"
out="$(curl -s "$U/api/reports/list?scope=kubernetes")"
ok "list: both runs, newest first, with report/AI flags" "python3 -c 'import json,sys; r=json.loads(sys.argv[1])[\"runs\"]; sys.exit(not (r[0][\"run\"]==\"$RUN\" and r[0][\"report\"] and r[0][\"ai\"] and r[1][\"run\"]==\"20261103_120000\" and not r[1][\"report\"]))' \"\$out\""
out="$(curl -s "$U/api/reports/data?scope=kubernetes&db=mysql&run=$RUN")"
ok "data: report + ai + fingerprint + historical list" "python3 -c 'import json,sys; d=json.loads(sys.argv[1]); sys.exit(not (d[\"ok\"] and len(d[\"report\"][\"_sha256\"])==64 and d[\"ai\"][\"status\"]==\"ok\" and d[\"historical\"][0][\"name\"]==\"01-pmm.png\"))' \"\$out\""
ok "page served" "curl -s '$U/workload-report' | grep -q 'Workload Insights and Assessment Report'"
ok "historical image served (local scope)" "[ \"\$(code '$U/api/reports/historical-image?scope=kubernetes&db=mysql&name=01-pmm.png')\" = 200 ]"
out="$(curl -s -X POST "$U/api/reports/build?scope=kubernetes&db=mysql&run=20261103_120000")"
ok "build runs workload_report.py for that run" "grep -q 'stand-in mysql kubernetes --run 20261103_120000' <<<\"\$out\""
out="$(curl -s -X POST "$U/api/reports/assess?scope=kubernetes&db=mysql&run=$RUN")"
ok "assess runs workload_assessment.py for that run" "grep -q 'stand-in mysql kubernetes --run $RUN' <<<\"\$out\""
echo "3) input checks"
ok "unknown scope refused" "[ \"\$(code '$U/api/reports/list?scope=evil')\" = 400 ]"
ok "unknown database refused" "[ \"\$(code '$U/api/reports/data?scope=kubernetes&db=oracle&run=$RUN')\" = 400 ]"
ok "a path as the run id refused" "[ \"\$(code '$U/api/reports/data?scope=kubernetes&db=mysql&run=..%2F..%2Fx')\" = 400 ]"
ok "a run with no report data: 404, not an error page" "[ \"\$(code '$U/api/reports/data?scope=kubernetes&db=mysql&run=20261103_120000')\" = 404 ]"
ok "image outside the demo folder refused" "[ \"\$(code '$U/api/reports/historical-image?scope=kubernetes&db=mysql&name=..%2F..%2F..%2F..%2Fshared%2Fconfig%2Fsecret.png')\" = 404 ]"
ok "local screenshots not shown on a cloud scope" "[ \"\$(code '$U/api/reports/historical-image?scope=aws&db=mysql&name=01-pmm.png')\" = 404 ]"
ok "build without a run refused" "[ \"\$(code -X POST '$U/api/reports/build?scope=kubernetes&db=mysql')\" = 400 ]"
echo "4) the page and the button"
H="$REPO/ui/frontend/public/workload-report.html"
n=$(grep -cE 'class="n">([1-9]|1[0-2])<' "$H")
ok "the page has the report's sections 2 to 12 (1 is the cover)" "[ $n -ge 11 ]"
ok "everything shown from files is escaped (no raw innerHTML of data)" "grep -q 'const esc = ' '$H' && ! grep -q 'innerHTML = rep' '$H'"
ok "Save as PDF = the browser's print view, with a print style" "grep -q 'window.print()' '$H' && grep -q '@media print' '$H'"
out="$(NM="$NM" F="$REPO/ui/frontend/src/components/DatabaseOperationsPanel.jsx" node -e 'const p=require(process.env.NM+"/@babel/parser"); p.parse(require("fs").readFileSync(process.env.F,"utf8"),{sourceType:"module",plugins:["jsx"]}); console.log("parsed")' 2>&1)"
ok "DatabaseOperationsPanel.jsx parses (JSX) and has the REPORT button" "grep -q parsed <<<\"\$out\" && grep -q 'dbplat-workload-report-button' '$REPO/ui/frontend/src/components/DatabaseOperationsPanel.jsx'"
out="$(node --check "$REPO/ui/frontend/src/server/proxy.js" 2>&1)"
ok "proxy.js syntax" "[ -z \"\$out\" ]"
echo "  == $pass passed, $fail failed =="
[ "$fail" = 0 ]
