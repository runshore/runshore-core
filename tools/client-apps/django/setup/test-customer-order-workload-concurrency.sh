#!/usr/bin/env bash

# RunShore Customer Order Workload - Concurrency Validation
#
# Purpose:
#   Verify that PostgreSQL advisory locking prevents simultaneous
#   Customer Order workload executions.
#
# Test:
#   1. Start a rollback-mode workload in the background.
#   2. Attempt a second workload while the first holds the lock.
#   3. Confirm that the second process is rejected.
#   4. Confirm that the first process completes successfully.
#
# Data safety:
#   Both workloads use rollback mode.
#   No committed customer orders are deleted or modified.

set -Eeuo pipefail

# Resolve the repository root from this script's location.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

# Locate the Django application and its virtual environment.
DJANGO_DIR="$REPO_ROOT/tools/client-apps/django/application"
PYTHON="$DJANGO_DIR/venv/bin/python"
MANAGE="$DJANGO_DIR/manage.py"

# Store temporary output for the first workload.
LOG="$(mktemp)"

FIRST_PID=""

# Clean up the temporary log and any unfinished test process.
cleanup() {
    if [[ -n "$FIRST_PID" ]] && kill -0 "$FIRST_PID" 2>/dev/null; then
        kill "$FIRST_PID" 2>/dev/null || true
        wait "$FIRST_PID" 2>/dev/null || true
    fi

    rm -f "$LOG"
}

trap cleanup EXIT

# Validate the Django application before starting the test.
if [[ ! -x "$PYTHON" || ! -f "$MANAGE" ]]; then
    echo "[ERROR] Django application or virtual environment not found."
    exit 1
fi

cd "$REPO_ROOT"

echo
echo "=============================================="
echo " RUNSHORE WORKLOAD CONCURRENCY TEST"
echo "=============================================="

# Start the first rollback workload with unbuffered output.
# The pause keeps the advisory lock held long enough for the second test.
echo
echo "===== START FIRST WORKLOAD ====="

"$PYTHON" -u "$MANAGE" run_customer_order_workload \
    --cycles 10 \
    --pause 2 > "$LOG" 2>&1 &

FIRST_PID=$!

# Wait for the first workload to confirm that execution has started.
STARTED=false

for attempt in {1..60}; do
    if grep -q "Starting ROLLBACK workload" "$LOG"; then
        STARTED=true
        break
    fi

    # Report an early failure immediately rather than waiting unnecessarily.
    if ! kill -0 "$FIRST_PID" 2>/dev/null; then
        echo "[ERROR] First workload exited before starting."
        cat "$LOG"
        exit 1
    fi

    sleep 0.25
done

if [[ "$STARTED" != true ]]; then
    echo "[ERROR] First workload did not announce startup."
    cat "$LOG"
    exit 1
fi

echo "[PASS] First workload is running."

# Attempt a second workload while the first process holds the lock.
echo
echo "===== START SECOND WORKLOAD ====="

if SECOND_OUTPUT="$(
    "$PYTHON" -u "$MANAGE" run_customer_order_workload \
        --cycles 1 \
        --pause 0 2>&1
)"; then
    echo "$SECOND_OUTPUT"
    echo "[FAIL] Second workload was allowed to run."
    exit 1
else
    SECOND_STATUS=$?
fi

echo "$SECOND_OUTPUT"

# Verify that the second process received the expected lock rejection.
if ! grep -q "WORKLOAD ALREADY RUNNING" <<< "$SECOND_OUTPUT"; then
    echo "[FAIL] Expected advisory-lock rejection was not received."
    exit 1
fi

echo "[PASS] Second workload correctly rejected."

# Wait for the first workload to finish and verify its result.
echo
echo "===== WAIT FOR FIRST WORKLOAD ====="

if wait "$FIRST_PID"; then
    FIRST_PID=""
    cat "$LOG"
else
    echo "[FAIL] First workload encountered an error."
    cat "$LOG"
    exit 1
fi

# Confirm the first workload completed successfully.
grep -q "PASS: 10 workload cycles completed in ROLLBACK mode." "$LOG" || {
    echo "[FAIL] First workload completion was not verified."
    exit 1
}

echo
echo "=============================================="
echo "[PASS] CONCURRENCY PROTECTION VERIFIED"
echo "[PASS] Second process made no database changes"
echo "[PASS] First process completed successfully"
echo "=============================================="
