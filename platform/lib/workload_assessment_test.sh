#!/usr/bin/env bash
# platform/lib/workload_assessment_test.sh  (dbplat-workload-assessment)
# Tests workload_assessment.py against a stand-in Anthropic API (local, no real model, no cost):
# what is sent (figures only, no tools, key only in the header), and that RunShore's checks keep
# good findings and reject invented metrics, wrong numbers, unknown evidence and bad labels.
#   bash platform/lib/workload_assessment_test.sh <repo>
set -u
REPO="$(cd "${1:-.}" && pwd)"
B="$(mktemp -d "${TMPDIR:-/tmp}/wlassess.XXXXXX")"
SRV=""; cleanup() { [ -n "$SRV" ] && kill "$SRV" 2>/dev/null; rm -rf "$B"; }; trap cleanup EXIT
mkdir -p "$B/platform/lib" "$B/shared/secrets/runtime" "$B/runtime/evidence/reports/kubernetes/mysql/20261103_100000"
cp "$REPO/platform/lib/workload_assessment.py" "$B/platform/lib/"
KEY="sk-ant-""TESTKEY-not-real-123"
D="$B/runtime/evidence/reports/kubernetes/mysql/20261103_100000"
python3 - "$D/report.json" <<'PY'
import json, sys
st = lambda a: {"samples": 30, "steady_samples": 24, "avg": a, "median": a, "p95": a * 1.1, "min": a * 0.4, "max": a * 1.2, "first": a, "last": a, "from": 1, "to": 2}
json.dump({"assessment": {"database": "mysql", "database_name": "MySQL", "scope": "kubernetes", "run_id": "20261103_100000"},
  "workload": {"summary": {"ops_avg": 100.0}, "unit": "sysbench transactions/s", "warmup_s": 60, "series": [[1, 2]] * 50},
  "metrics": [
   {"id": "tps", "category": "A", "label": "Transactions per second", "unit": "tx/s", "kind": "workload", "field": "ops_per_sec", "source": "sysbench", "method": "m", "available": True, "stats": st(100.0), "series": [[1, 100]] * 50},
   {"id": "latency_p95_ms", "category": "B", "label": "p95 latency", "unit": "ms", "kind": "workload", "field": "latency_ms", "source": "sysbench", "method": "m", "available": True, "stats": st(20.0), "series": []},
   {"id": "slow_queries_per_sec", "category": "B", "label": "Slow queries", "unit": "q/s", "kind": "dbstats", "field": "slow_queries_per_sec", "source": "s", "method": "m", "available": False, "why_not": "no data"}],
  "tests": [{"test": "REPLICATION", "outcome": "PASS", "start": 1793600150.0, "end": 1793600185.0, "low": 40.0, "low_pct": 40.0, "baseline": 100.0}],
  "tools": {"newrelic": {"ops_avg": None, "why_not": "not deployed", "measures": "queries/s"}},
  "timeline": [{"t": 1, "at": "10:00:00", "event": "workload START", "source": "run.json"}],
  "limitations": [{"item": "p99 latency", "category": "B", "reason": "sysbench reports p95 only", "kind": "not collected by RunShore"}],
  "coverage": {}, "rules": "r"}, open(sys.argv[1], "w"), indent=1)
PY
cat > "$B/server.py" <<'PY'
import http.server, json, os, sys
B = sys.argv[1]
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_POST(self):
        body = self.rfile.read(int(self.headers["content-length"])).decode()
        open(os.path.join(B, "requests.log"), "a").write(json.dumps({"key": self.headers.get("x-api-key"), "body": body}) + "\n")
        mode = open(os.path.join(B, "mode")).read().strip()
        if mode == "401":
            self.send_response(401); self.end_headers()
            self.wfile.write(json.dumps({"error": {"type": "authentication_error", "message": "invalid x-api-key"}}).encode()); return
        text = open(os.path.join(B, "answer." + mode)).read()
        self.send_response(200); self.send_header("content-type", "application/json"); self.end_headers()
        self.wfile.write(json.dumps({"content": [{"type": "text", "text": text}], "stop_reason": "end_turn", "usage": {"input_tokens": 1, "output_tokens": 1}}).encode())
s = http.server.HTTPServer(("127.0.0.1", 0), H)
open(os.path.join(B, "port"), "w").write(str(s.server_port))
s.serve_forever()
PY
python3 - "$B" <<'PY'
import json, sys
B = sys.argv[1]
good = {"title": "Throughput observations", "findings": [
  {"statement": "Throughput averaged 100 tx/s after warm-up.", "label": "measured", "evidence": ["tps"], "values": [{"metric": "tps", "stat": "avg", "value": 100.0}]},
  {"statement": "During REPLICATION throughput fell to 40 tx/s (40% of normal).", "label": "trend", "evidence": ["test:0"]}]}
rec = {"title": "Recommendations", "findings": [
  {"statement": "Collect p99 latency to see the slowest transactions.", "label": "recommendation", "evidence": ["limitation:0"]}]}
json.dump({"sections": [good, rec], "overall_conclusion": "Steady run.", "confidence": "medium", "confidence_reason": "one run"}, open(B + "/answer.good", "w"))
bad = {"title": "Query performance observations", "findings": [
  {"statement": "p99 latency was 55 ms.", "label": "measured", "evidence": ["latency_p99_ms"], "values": [{"metric": "latency_p99_ms", "stat": "avg", "value": 55}]},
  {"statement": "p95 latency averaged 35 ms.", "label": "measured", "evidence": ["latency_p95_ms"], "values": [{"metric": "latency_p95_ms", "stat": "avg", "value": 35}]},
  {"statement": "There were no slow queries.", "label": "measured", "evidence": ["slow_queries_per_sec"], "values": [{"metric": "slow_queries_per_sec", "stat": "avg", "value": 0}]},
  {"statement": "The disk is the bottleneck.", "label": "measured", "evidence": ["limitation:0"]},
  {"statement": "Probably the buffer pool.", "label": "guess", "evidence": ["tps"]},
  {"statement": "See the PMM QAN page.", "label": "possible_explanation", "evidence": ["pmm:qan"]},
  {"statement": "p95 latency averaged 20 ms.", "label": "measured", "evidence": ["latency_p95_ms"], "values": [{"metric": "latency_p95_ms", "stat": "avg", "value": 20.0}]}]}
open(B + "/answer.mixed", "w").write("Here is the assessment:\n```json\n" + json.dumps({"sections": [good, bad]}) + "\n```")
open(B + "/answer.notjson", "w").write("I think the run was fine overall.")
PY
python3 "$B/server.py" "$B" & SRV=$!
for _ in $(seq 1 50); do [ -s "$B/port" ] && break; sleep 0.1; done
export ROOT_DIR="$B" ANTHROPIC_BASE_URL="http://127.0.0.1:$(cat "$B/port")"
unset ANTHROPIC_API_KEY ANTHROPIC_MODEL
A="$D/ai.json"
pass=0; fail=0; out=""
ok() { if eval "$2"; then echo "  [PASS] $1"; pass=$((pass+1)); else echo "  [FAIL] $1"; printf '%s\n' "$out" | sed 's/^/     | /'; fail=$((fail+1)); fi; }
q() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$A" "$1"; }
run() { (cd "$B" && python3 platform/lib/workload_assessment.py mysql kubernetes 2>&1); }
sha() { shasum -a 256 "$D/report.json" | cut -c1-64; }
S0="$(sha)"

echo "1) no API key: says so, makes nothing"
out="$(run)"; ok "explains the missing setting, no ai.json" "grep -q 'ANTHROPIC_API_KEY is not set' <<<\"\$out\" && [ ! -f '$A' ]"
printf 'ANTHROPIC_API_KEY=%s\nANTHROPIC_MODEL=test-model\n' "$KEY" > "$B/shared/secrets/runtime/secrets.env"
echo "2) a good answer"
echo good > "$B/mode"; out="$(run)"
ok "status ok, 3 findings kept, none rejected" "[ \"\$(q 'd[\"status\"], sum(len(s[\"findings\"]) for s in d[\"sections\"]), len(d[\"rejected\"])')\" = \"('ok', 3, 0)\" ]"
ok "labels and evidence kept; saved next to report.json with ai.md" "[ \"\$(q 'd[\"sections\"][0][\"findings\"][0][\"label\"], d[\"sections\"][0][\"findings\"][0][\"evidence\"]')\" = \"('measured', ['tps'])\" ] && [ -f '$D/ai.md' ]"
ok "records model, report fingerprint and read-only note" "[ \"\$(q 'd[\"model\"], d[\"report_sha256\"]==\"$S0\", \"no tools\" in d[\"read_only\"]')\" = \"('test-model', True, True)\" ]"
ok "the model got no tools and no chart series" "python3 -c 'import json,sys; r=json.loads(open(sys.argv[1]).read().splitlines()[-1]); b=json.loads(r[\"body\"]); sys.exit(\"tools\" in b or \"series\" in b[\"messages\"][0][\"content\"])' '$B/requests.log'"
ok "the key went only in the header" "python3 -c 'import json,sys; r=json.loads(open(sys.argv[1]).read().splitlines()[-1]); sys.exit(not (r[\"key\"]==\"$KEY\" and \"$KEY\" not in r[\"body\"]))' '$B/requests.log'"
echo "3) an answer with made-up and wrong findings"
echo mixed > "$B/mode"; out="$(run)"
ok "status partial: the 3 good ones kept, the 6 bad ones rejected" "[ \"\$(q 'd[\"status\"], sum(len(s[\"findings\"]) for s in d[\"sections\"]), len(d[\"rejected\"])')\" = \"('partial', 3, 6)\" ]"
ok "invented metric (p99) rejected" "[ \"\$(q 'any(\"latency_p99_ms\" in \" \".join(r[\"why\"]) for r in d[\"rejected\"])')\" = True ]"
ok "wrong number (35 vs 20) rejected, the right one (20) kept" "[ \"\$(q 'any(\"quoted as 35\" in \" \".join(r[\"why\"]) for r in d[\"rejected\"]) and any(f[\"statement\"].startswith(\"p95 latency averaged 20\") for s in d[\"sections\"] for f in s[\"findings\"])')\" = True ]"
ok "a metric with no data is not read as zero" "[ \"\$(q 'any(\"no data in this run\" in \" \".join(r[\"why\"]) for r in d[\"rejected\"])')\" = True ]"
ok "'measured' citing only a limitation rejected" "[ \"\$(q 'any(\"must cite a metric\" in \" \".join(r[\"why\"]) for r in d[\"rejected\"])')\" = True ]"
ok "unknown label and unknown evidence id rejected" "[ \"\$(q 'any(\"label\" in \" \".join(r[\"why\"]) for r in d[\"rejected\"]) and any(\"pmm:qan\" in \" \".join(r[\"why\"]) for r in d[\"rejected\"])')\" = True ]"
ok "ai.md lists the rejected ones apart from the findings" "grep -q 'Rejected by RunShore' '$D/ai.md'"
echo "4) answers that cannot be used"
echo notjson > "$B/mode"; out="$(run)"; rc=$?
ok "not JSON: status failed, said so" "[ \"\$(q 'd[\"status\"]')\" = failed ] && grep -q 'not valid JSON' <<<\"\$out\""
echo 401 > "$B/mode"; out="$(run)"
ok "API refuses the key: failed with the API's reason" "[ \"\$(q 'd[\"status\"]')\" = failed ] && grep -q 'HTTP 401' <<<\"\$out\""
echo "6) HTTPS certificates (dbplat-ai-tls): python.org Python on macOS has none of its own"
out="$(cd "$B" && SSL_CERT_FILE=/nonexistent SSL_CERT_DIR=/nonexistent python3 -I -c 'import sys; sys.path.insert(0, "platform/lib"); import workload_assessment as w; print(w.tls_context().cert_store_stats().get("x509_ca", 0))' 2>&1)"
ok "with no certificates of its own, it still has a certificate list to check the API with" "[ \"\${out:-0}\" -gt 0 ] 2>/dev/null"
ok "the stand-in API (http) still works without a certificate list" "grep -q 'urlopen(req, timeout=120, context=tls_context() if req.full_url.startswith(\"https:\") else None)' '$B/platform/lib/workload_assessment.py'"
echo "5) safety"
ok "the key is never printed or saved" "! grep -rq '$KEY' '$D' && ! grep -q '$KEY' <<<\"\$out\""
ok "report.json is never changed" "[ \"\$(sha)\" = '$S0' ]"
echo "  == $pass passed, $fail failed =="
[ "$fail" = 0 ]
