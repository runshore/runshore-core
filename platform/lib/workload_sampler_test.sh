#!/usr/bin/env bash
# platform/lib/workload_sampler_test.sh  (dbplat-workload-sampler)
# Tests workload_sampler.py together with workload_timer.sh, using the REAL collector code
# (observability/splunk/lib/workload_to_splunk.py) and a stand-in kubectl that returns a
# MySQL node, a password, status counters, sysbench lines and kubectl-top output.
#   bash platform/lib/workload_sampler_test.sh <repo>
set -u
REPO="$(cd "${1:-.}" && pwd)"
B="$(mktemp -d "${TMPDIR:-/tmp}/wlsampler.XXXXXX")"
cleanup() { pkill -f "$B/platform/lib/workload_sampler.py" 2>/dev/null; pkill -f "[w]orkload_timer.sh watch" 2>/dev/null; rm -rf "$B"; }
trap cleanup EXIT
mkdir -p "$B/platform/lib" "$B/observability/splunk/lib" "$B/shared/env" "$B/runtime/state" "$B/bin"
cp "$REPO/platform/lib/workload_timer.sh" "$REPO/platform/lib/workload_sampler.py" "$B/platform/lib/"
cp "$REPO/observability/splunk/lib/workload_to_splunk.py" "$B/observability/splunk/lib/"
printf 'KUBE_CONTEXT=test-ctx; export KUBE_CONTEXT\n' > "$B/shared/env/resolve_scope.sh"
PW="S3cr3tPW-not-real"
cat > "$B/bin/kubectl" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$B/kubectl.calls"
a=" \$* "
case "\$a" in
  *" get secret "*)  printf '%s' "\$(printf '%s' '$PW' | base64)"; exit 0 ;;
  *" get pods "*"-n mysql "*"component=pxc"*) echo pxc-db-pxc-0; exit 0 ;;
  *" logs mysql-sysbench-workload "*)
     ts=\$(date -u +%Y-%m-%dT%H:%M:%S.000000000Z)
     echo "\$ts [ \$(( \$(date +%s) % 1000 ))s ] thds: 4 tps: 325.04 qps: 6505.55 (r/w/o: 4554.29/1089.01/862.25) lat (ms,95%): 31.37 err/s: 0.00 reconn/s: 0.00"; exit 0 ;;
  *" exec "*"pxc-db-pxc-0"*)
     cat > /dev/null
     q=\$(( \$(date +%s) * 100 ))
     printf 'Threads_connected\t5\nThreads_running\t2\nQuestions\t%s\nCom_select\t%s\nInnodb_buffer_pool_read_requests\t%s\nInnodb_buffer_pool_reads\t10\nwsrep_local_state_comment\tSynced\n' "\$q" "\$q" "\$q"; exit 0 ;;
  *" top pod "*"-n mysql "*) echo "pxc-db-pxc-0 pxc 250m 512Mi"; exit 0 ;;
esac
exit 1
EOF
chmod +x "$B/bin/kubectl"
mk() {   # db dir
  mkdir -p "$B/$2"; local hook="$B/platform/lib/workload_timer.sh"
  printf '#!/usr/bin/env bash\nbash %s arm %s %s\ntouch "%s/on-%s"\necho started\n' "$hook" "$1" "$3" "$B" "$1" > "$B/$2/start.sh"
  printf '#!/usr/bin/env bash\nbash %s disarm %s\nrm -f "%s/on-%s"\necho stopped\n' "$hook" "$1" "$B" "$1" > "$B/$2/stop.sh"
  printf '#!/usr/bin/env bash\nbash %s check %s\n[ -f "%s/on-%s" ] && echo "STATUS: RUNNING" || echo "STATUS: IDLE"\n' "$hook" "$1" "$B" "$1" > "$B/$2/status.sh"
}
mk mysql db-platform/mysql/workload ""
export ROOT_DIR="$B" SCOPE=kubernetes WORKLOAD_TIMER_EVERY=1 WORKLOAD_MAX_MINUTES=60 PATH="$B/bin:$PATH" \
       SAMPLER_INTERVAL=1 SAMPLER_STATS_EVERY=1
MY="$B/db-platform/mysql/workload"; S="$B/runtime/state/workload"
pass=0; fail=0; out=""
ok() { if eval "$2"; then echo "  [PASS] $1"; pass=$((pass+1)); else echo "  [FAIL] $1"; printf '%s\n' "$out" | sed 's/^/     | /'; fail=$((fail+1)); fi; }
rundir() { find "$B/runtime/evidence/workload/kubernetes/mysql" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort | tail -1; }
jget() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get(sys.argv[2]))' "$1" "$2"; }
spid() { cat "$S/mysql.sampler.pid" 2>/dev/null; }

echo "1) START starts the sampler; it saves this database's samples"
out="$(bash $MY/start.sh)"; ok "START says where the evidence goes" "grep -q 'Workload evidence: saved every' <<<\"\$out\""
sleep 5; R="$(rundir)"
ok "run folder and run.json made" "[ -n '$R' ] && [ -f '$R/run.json' ]"
ok "workload, dbstats and resources samples" "grep -q '\"kind\":\"workload\"' '$R/samples.jsonl' && grep -q '\"kind\":\"dbstats\"' '$R/samples.jsonl' && grep -q '\"kind\":\"resources\"' '$R/samples.jsonl'"
ok "parsed figures kept (qps, threads_connected, cpu)" "grep -q '\"qps\":6505.55' '$R/samples.jsonl' && grep -q '\"threads_connected\":5' '$R/samples.jsonl' && grep -q '\"cpu_millicores\":250' '$R/samples.jsonl'"
ok "counters become rates on the 2nd sample" "grep -q 'questions_per_sec' '$R/samples.jsonl'"
ok "the platform's context for the scope is used" "grep -q -- '--context test-ctx' '$B/kubectl.calls'"
ok "the password is never on a command line or in the evidence" "! grep -rq '$PW' '$B/kubectl.calls' '$B/runtime/evidence' $S/*.log"
echo "2) a second START keeps the same sampler and run"
p1="$(spid)"; out="$(bash $MY/start.sh)"
ok "same sampler, same run folder" "[ \"\$(spid)\" = '$p1' ] && [ \"\$(rundir)\" = '$R' ] && [ \$(pgrep -f 'workload_sampler.py run mysql' | wc -l) = 1 ]"
echo "3) STATUS output"
out="$(bash $MY/status.sh)"; ok "no sampler line, nothing the app reads as on (besides STATUS)" "! grep -v '^STATUS' <<<\"\$out\" | grep -qi -e running -e evidence"
echo "4) sampler killed -> STATUS restarts it in the same run"
kill "$(spid)"; sleep 1; out="$(bash $MY/status.sh)"; sleep 2
ok "restarted, same run, restarts=1" "pgrep -f 'workload_sampler.py run mysql' >/dev/null && [ \"\$(rundir)\" = '$R' ] && [ \"\$(jget '$R/run.json' restarts)\" = 1 ]"
echo "5) STOP stops it and closes the run"
out="$(bash $MY/stop.sh)"; sleep 1
ok "sampler gone, run ended (stopped)" "! pgrep -f 'workload_sampler.py run mysql' >/dev/null && [ \"\$(jget '$R/run.json' end_reason)\" = stopped ] && [ \"\$(jget '$R/run.json' ended)\" != None ]"
ok "STOP says how many samples were saved" "grep -q 'Workload evidence saved:' <<<\"\$out\""
ok "no sampler state left" "[ ! -f $S/mysql.sampler.pid ] && [ ! -f $S/mysql.sampler.run ]"
ok "no output line contains the word the app reads as on" "! grep -qi running <<<\"\$out\""
echo "6) the time limit stops workload and sampler"
sleep 1; out="$(WORKLOAD_TIMER_SECONDS=3 bash $MY/start.sh)"; sleep 8; R2="$(rundir)"
ok "new run folder for the new START" "[ '$R2' != '$R' ]"
ok "sampler gone, run ended by the time limit" "! pgrep -f 'workload_sampler.py run mysql' >/dev/null && [ \"\$(jget '$R2/run.json' end_reason)\" = 'time limit' ]"
echo "7) WORKLOAD_SAMPLER=0 turns it off"
sleep 1; out="$(WORKLOAD_SAMPLER=0 bash $MY/start.sh)"; sleep 2
ok "no sampler" "! pgrep -f 'workload_sampler.py run mysql' >/dev/null && ! grep -q 'Workload evidence' <<<\"\$out\""
bash $MY/stop.sh >/dev/null
echo "8) no limit (WORKLOAD_MAX_MINUTES=0): sampler on, STOP ends it"
sleep 1; out="$(WORKLOAD_MAX_MINUTES=0 bash $MY/start.sh)"; sleep 3
ok "sampler on without a timer" "pgrep -f 'workload_sampler.py run mysql' >/dev/null"
bash $MY/stop.sh >/dev/null; sleep 1
ok "STOP ends it" "! pgrep -f 'workload_sampler.py run mysql' >/dev/null"
echo "  == $pass passed, $fail failed =="
[ "$fail" = 0 ]
