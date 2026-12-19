#!/usr/bin/env bash
# platform/lib/workload_health_test.sh REPO  (dbplat-workload-degraded) -- regression test:
# the shared rule on made-up workload output, all four databases
R="$1"; fails=0
chk() { if [[ "$2" == "$3" ]]; then echo "    [PASS] $1: $2"; else echo "    [FAIL] $1: got $2, want $3"; fails=$((fails+1)); fi; }
(
  kubectl_scoped() { case "$*" in *jsonpath*|*since=120s*) echo "";; *since=60s*) echo "$FAKELOG";; esac; }
  source "$R/db-platform/mysql/workload/kubernetes/liveness.sh"
  FAKELOG='[ 61s ] thds: 2 tps: 0.16 qps: 2.17 (r/w/o: 1.36/0.27/0.54) lat (ms,95%): 18738.17 err/s: 0.12 reconn/s: 0.00'
  chk "MySQL 0.16 tps + errors (19:09)" "$(mysql_workload_liveness mysql p | sed -n 1p)" degraded
  FAKELOG='[ 61s ] thds: 4 tps: 310.5 qps: 6210 (r/w/o: 1/1/1) lat (ms,95%): 25.3 err/s: 0.00 reconn/s: 0.00'
  chk "MySQL 310 tps, no errors" "$(mysql_workload_liveness mysql p | sed -n 1p)" live
  exit $fails
); fails=$((fails+$?))
(
  source "$R/db-platform/postgres/workload/kubernetes/liveness.sh"; f="$(mktemp)"
  echo "progress: 10.0 s, 0.4 tps, lat 4.9 ms stddev 2.1, 0 failed" > "$f"; chk "PostgreSQL 0.4 tps" "$(postgres_workload_liveness "$f" | sed -n 1p)" degraded
  echo "progress: 10.0 s, 100 tps, lat 4 ms stddev 2, 80 failed" > "$f"; chk "PostgreSQL 16 failed/s of 100" "$(postgres_workload_liveness "$f" | sed -n 1p)" degraded
  echo "progress: 10.0 s, 812.3 tps, lat 4.9 ms stddev 2.1, 0 failed" > "$f"; chk "PostgreSQL 812 tps" "$(postgres_workload_liveness "$f" | sed -n 1p)" live
  rm -f "$f"; exit $fails
); fails=$((fails+$?))
(
  kubectl() { case "$*" in *since=60s*) echo "$FAKELOG";; *) echo "";; esac; }
  source "$R/db-platform/mongodb/workload/kubernetes/liveness.sh"
  FAKELOG='x 20 sec: 9500 operations; 48.2 current ops/sec; [READ: Count=240] [UPDATE-FAILED: Count=200, Max=3]'
  chk "MongoDB 20 failed/s of 48" "$(mongodb_workload_liveness c n p | sed -n 1p)" degraded
  FAKELOG='x 20 sec: 9500 operations; 480.2 current ops/sec; [READ: Count=2400, Max=1]'
  chk "MongoDB 480 ops/s" "$(mongodb_workload_liveness c n p | sed -n 1p)" live
  exit $fails
); fails=$((fails+$?))
(
  kubectl() { printf 'AGE 3\n%s\n' "$FAKELOG"; }
  source "$R/db-platform/sybase/workload/kubernetes/liveness.sh"
  FAKELOG=$'t SYBASE_PROGRESS elapsed=10 operations=900 ops_sec=0.5 failed=0\nt SYBASE_PROGRESS elapsed=200 operations=1000 ops_sec=0.5 failed=0'
  chk "Sybase 0.5 ops/s" "$(sybase_workload_liveness n c p | sed -n 1p)" degraded
  FAKELOG=$'t SYBASE_PROGRESS elapsed=10 operations=900 ops_sec=80 failed=0\nt SYBASE_PROGRESS elapsed=11 operations=1000 ops_sec=80 failed=50'
  chk "Sybase 50 failed/s of 80" "$(sybase_workload_liveness n c p | sed -n 1p)" degraded
  FAKELOG=$'t SYBASE_PROGRESS elapsed=10 operations=900 ops_sec=90 failed=0\nt SYBASE_PROGRESS elapsed=11 operations=1000 ops_sec=90.91 failed=0'
  chk "Sybase 91 ops/s" "$(sybase_workload_liveness n c p | sed -n 1p)" live
  FAKELOG=$'t SYBASE_PROGRESS elapsed=10 operations=900 ops_sec=80 failed=0\nt SYBASE_PROGRESS elapsed=11 operations=900 ops_sec=80 failed=0'
  chk "Sybase no new rows" "$(sybase_workload_liveness n c p | sed -n 1p)" stalled
  exit $fails
); fails=$((fails+$?))
exit $fails
