#!/usr/bin/env bash
###############################################################################
# TEST: tests/workload-liveness/test_kubernetes_liveness.sh
# PURPOSE: Exercise the four database Kubernetes liveness wrappers using mocks.
#
# WHERE TO RUN:
#   Repository root:
#     bash tests/workload-liveness/test_kubernetes_liveness.sh
#
# SAFETY:
#   No Kubernetes cluster, database, pod or container is contacted.
#   kubectl and kubectl_scoped are shell mocks returning synthetic output.
###############################################################################

set -Eeuo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FAILURES=0
PASSES=0

pass() {
    printf '[PASS] %s\n' "$1"
    PASSES=$((PASSES + 1))
}

fail() {
    printf '[FAIL] %s — expected %s, got %s\n' "$1" "$2" "$3"
    FAILURES=$((FAILURES + 1))
}

assert_state() {
    local description="$1"
    local expected="$2"
    local actual="$3"

    if [[ "${actual}" == "${expected}" ]]; then
        pass "${description}"
    else
        fail "${description}" "${expected}" "${actual}"
    fi
}

# ---------------------------------------------------------------------------
# MySQL: kubectl_scoped is supplied by the production caller; mock it here.
# ---------------------------------------------------------------------------
source "${REPO_ROOT}/db-platform/mysql/workload/kubernetes/liveness.sh"

MYSQL_LOG=""
MYSQL_WAITING_REASON=""
kubectl_scoped() {
    case "$*" in
        *"jsonpath="*)
            printf '%s' "${MYSQL_WAITING_REASON}"
            ;;
        *"--since=120s"*)
            printf '%s\n' "${MYSQL_LOG}"
            ;;
        *"--since=60s"*)
            printf '%s\n' "${MYSQL_LOG}"
            ;;
        *)
            return 0
            ;;
    esac
}

MYSQL_LOG='[ 5s ] thds: 4 tps: 310.5 qps: 6210 lat (ms,95%): 25.3 err/s: 0.00'
assert_state "MySQL healthy throughput" "live" \
    "$(mysql_workload_liveness test-ns test-pod | sed -n '1p')"

MYSQL_LOG='[ 5s ] thds: 4 tps: 0.16 qps: 2 lat (ms,95%): 18738 err/s: 0.12'
assert_state "MySQL low throughput and errors" "degraded" \
    "$(mysql_workload_liveness test-ns test-pod | sed -n '1p')"

MYSQL_WAITING_REASON="CrashLoopBackOff"
assert_state "MySQL waiting container" "stalled" \
    "$(mysql_workload_liveness test-ns test-pod | sed -n '1p')"
MYSQL_WAITING_REASON=""

MYSQL_LOG="FATAL: synthetic failure"
assert_state "MySQL fatal log entry" "stalled" \
    "$(mysql_workload_liveness test-ns test-pod | sed -n '1p')"

MYSQL_LOG="Preparing database tables"
assert_state "MySQL preparation in progress" "starting" \
    "$(mysql_workload_liveness test-ns test-pod | sed -n '1p')"

MYSQL_LOG="No recognised workload output"
assert_state "MySQL no progress or preparation" "stalled" \
    "$(mysql_workload_liveness test-ns test-pod | sed -n '1p')"

# ---------------------------------------------------------------------------
# PostgreSQL: exercise fresh progress, low TPS, startup and stale log paths.
# ---------------------------------------------------------------------------
source "${REPO_ROOT}/db-platform/postgres/workload/kubernetes/liveness.sh"
PG_LOG="$(mktemp)"
trap 'rm -f "${PG_LOG}"' EXIT

printf 'progress: 10.0 s, 812.3 tps, lat 4.9 ms stddev 2.1, 0 failed\n' > "${PG_LOG}"
touch "${PG_LOG}"
assert_state "PostgreSQL healthy throughput" "live" \
    "$(postgres_workload_liveness "${PG_LOG}" | sed -n '1p')"

printf 'progress: 10.0 s, 0.4 tps, lat 4.9 ms stddev 2.1, 0 failed\n' > "${PG_LOG}"
touch "${PG_LOG}"
assert_state "PostgreSQL low throughput" "degraded" \
    "$(postgres_workload_liveness "${PG_LOG}" | sed -n '1p')"

: > "${PG_LOG}"
touch "${PG_LOG}"
assert_state "PostgreSQL no progress during startup window" "starting" \
    "$(postgres_workload_liveness "${PG_LOG}" | sed -n '1p')"

printf 'progress: 10.0 s, 812.3 tps, lat 4.9 ms stddev 2.1, 0 failed\n' > "${PG_LOG}"
touch -t 202001010000 "${PG_LOG}"
assert_state "PostgreSQL stale progress" "stalled" \
    "$(postgres_workload_liveness "${PG_LOG}" | sed -n '1p')"

assert_state "PostgreSQL missing log" "starting" \
    "$(postgres_workload_liveness "${PG_LOG}.missing" | sed -n '1p')"

# ---------------------------------------------------------------------------
# MongoDB: mock kubectl and supply synthetic YCSB output.
# ---------------------------------------------------------------------------
source "${REPO_ROOT}/db-platform/mongodb/workload/kubernetes/liveness.sh"
MONGO_LOG=""
kubectl() {
    case "$*" in
        *"--since=60s"*)
            printf '%s\n' "${MONGO_LOG}"
            ;;
        *"--since=120s"*)
            printf '%s\n' "${MONGO_LOG}"
            ;;
        *)
            return 0
            ;;
    esac
}

MONGO_LOG='x 20 sec: 9500 operations; 480.2 current ops/sec; [READ: Count=2400, Max=1]'
assert_state "MongoDB healthy throughput" "live" \
    "$(mongodb_workload_liveness test-context test-ns test-pod | sed -n '1p')"

MONGO_LOG='x 20 sec: 9500 operations; 48.2 current ops/sec; [UPDATE-FAILED: Count=200, Max=3]'
assert_state "MongoDB high failed-operation rate" "degraded" \
    "$(mongodb_workload_liveness test-context test-ns test-pod | sed -n '1p')"

MONGO_LOG='[INFO] Loading workload dataset'
assert_state "MongoDB dataset preparation" "starting" \
    "$(mongodb_workload_liveness test-context test-ns test-pod | sed -n '1p')"

MONGO_LOG='No recognised YCSB output'
assert_state "MongoDB no progress" "stalled" \
    "$(mongodb_workload_liveness test-context test-ns test-pod | sed -n '1p')"

# ---------------------------------------------------------------------------
# Sybase: mock the read-only kubectl exec response from the ASE pod.
# ---------------------------------------------------------------------------
source "${REPO_ROOT}/db-platform/sybase/workload/kubernetes/liveness.sh"
SYBASE_OUTPUT=""
kubectl() {
    printf '%s\n' "${SYBASE_OUTPUT}"
}

SYBASE_OUTPUT=$'AGE 2\nt SYBASE_PROGRESS elapsed=10 operations=900 ops_sec=90 failed=0\nt SYBASE_PROGRESS elapsed=11 operations=1000 ops_sec=90.91 failed=0'
assert_state "Sybase healthy progress" "live" \
    "$(sybase_workload_liveness test-ns ase test-pod | sed -n '1p')"

SYBASE_OUTPUT=$'AGE 2\nt SYBASE_PROGRESS elapsed=10 operations=900 ops_sec=90 failed=0\nt SYBASE_PROGRESS elapsed=11 operations=1000 ops_sec=90.91 failed=50'
assert_state "Sybase failed batch rate" "degraded" \
    "$(sybase_workload_liveness test-ns ase test-pod | sed -n '1p')"

SYBASE_OUTPUT=$'AGE 2\nt SYBASE_PROGRESS elapsed=10 operations=900 ops_sec=90 failed=0'
assert_state "Sybase only one progress record" "starting" \
    "$(sybase_workload_liveness test-ns ase test-pod | sed -n '1p')"

SYBASE_OUTPUT=$'AGE 90\nt SYBASE_PROGRESS elapsed=10 operations=900 ops_sec=90 failed=0\nt SYBASE_PROGRESS elapsed=11 operations=1000 ops_sec=90.91 failed=0'
assert_state "Sybase stale progress log" "stalled" \
    "$(sybase_workload_liveness test-ns ase test-pod | sed -n '1p')"

SYBASE_OUTPUT=$'AGE 2\nt SYBASE_PROGRESS elapsed=10 operations=900 ops_sec=90 failed=0\nt SYBASE_PROGRESS elapsed=11 operations=900 ops_sec=90 failed=0'
assert_state "Sybase no increase in operation count" "stalled" \
    "$(sybase_workload_liveness test-ns ase test-pod | sed -n '1p')"

printf '\nResults: %s passed, %s failed\n' "${PASSES}" "${FAILURES}"
if (( FAILURES > 0 )); then
    exit 1
fi
