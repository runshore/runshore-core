#!/usr/bin/env bash
# platform/lib/workload_log_health_test.sh REPO  (dbplat-workload-docker) -- regression test:
# Docker-scope workload logs, all four databases
R="$1"; fails=0; T="$(mktemp -d)"
source "$R/platform/lib/workload_log_health.sh"
chk() { if [[ "$2" == "$3" ]]; then echo "    [PASS] $1: $2"; else echo "    [FAIL] $1: got $2, want $3"; fails=$((fails+1)); fi; }
v() { workload_log_health "$1" "$2" | sed -n 1p; }
printf '[ 5s ] thds: 4 tps: 0.16 qps: 2 (r/w/o: 1/1/1) lat (ms,95%%): 18738.17 err/s: 0.12 reconn/s: 0.00\n' > "$T/m"; chk "MySQL 0.16 tps + errors" "$(v mysql "$T/m")" degraded
printf '[ 5s ] thds: 4 tps: 310.5 qps: 6210 (r/w/o: 1/1/1) lat (ms,95%%): 25.3 err/s: 0.00 reconn/s: 0.00\n' > "$T/m"; chk "MySQL 310 tps" "$(v mysql "$T/m")" live
printf 'progress: 10.0 s, 812.3 tps, lat 4.9 ms stddev 2.1, 0 failed\n' > "$T/p"; chk "PostgreSQL 812 tps" "$(v postgres "$T/p")" live
printf 'progress: 10.0 s, 100 tps, lat 4 ms stddev 2, 80 failed\n' > "$T/p"; chk "PostgreSQL 16 failed/s of 100" "$(v postgres "$T/p")" degraded
printf 'x 20 sec: 9500 operations; 480.2 current ops/sec; [READ: Count=2400]\n' > "$T/o"; chk "MongoDB 480 ops/s" "$(v mongodb "$T/o")" live
printf 'x 20 sec: 9500 operations; 48.2 current ops/sec; [UPDATE-FAILED: Count=200]\n' > "$T/o"; chk "MongoDB 20 failed/s of 48" "$(v mongodb "$T/o")" degraded
printf 't SYBASE_PROGRESS elapsed=10 operations=900 ops_sec=90 failed=0\nt SYBASE_PROGRESS elapsed=11 operations=1000 ops_sec=90.91 failed=0\n' > "$T/s"; chk "Sybase 100 rows/s" "$(v sybase "$T/s")" live
printf 't SYBASE_PROGRESS elapsed=10 operations=900 ops_sec=90 failed=0\nt SYBASE_PROGRESS elapsed=12 operations=1000 ops_sec=83 failed=1\n' > "$T/s"; chk "Sybase 1 failed batch of 2" "$(v sybase "$T/s")" degraded
printf 't SYBASE_PROGRESS elapsed=10 operations=900 ops_sec=90 failed=0\nt SYBASE_PROGRESS elapsed=12 operations=900 ops_sec=75 failed=0\n' > "$T/s"; chk "Sybase no new rows" "$(v sybase "$T/s")" stalled
printf 'Loading workload...\n' > "$T/n"; chk "fresh log, no report yet" "$(v mysql "$T/n")" starting
printf '[ 5s ] thds: 4 tps: 310.5 qps: 6210 lat (ms,95%%): 25.3 err/s: 0.00\n' > "$T/old"; touch -t 202001010000 "$T/old"; chk "log not moving" "$(v mysql "$T/old")" stalled
chk "no log at all" "$(v mysql "$T/none")" starting
rm -rf "$T"; exit $fails
