#!/usr/bin/env bash

# Run the Django Customer Order workload and permanently save each
# generated order in PostgreSQL for application and monitoring demonstrations.

set -euo pipefail

# Resolve the repository root from this script's location.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

# Define Django application paths.
DJANGO_DIR="$REPO_ROOT/tools/client-apps/django/application"
PYTHON="$DJANGO_DIR/venv/bin/python"
MANAGE="$DJANGO_DIR/manage.py"

# Define the directory used to retain assessment evidence.
REPORT_DIR="$REPO_ROOT/runtime/assessments/django"

# Request the number of orders to generate.
echo
echo "============================================"
echo " RunShore Customer Order - COMMIT Workload"
echo "============================================"
echo
read -r -p "Enter number of orders to generate: " CYCLE_NO

# Accept only positive whole numbers.
if [[ ! "$CYCLE_NO" =~ ^[1-9][0-9]*$ ]]; then
    echo "ERROR: Enter a positive whole number."
    exit 1
fi

# Confirm that the Django environment and management command exist.
if [[ ! -x "$PYTHON" || ! -f "$MANAGE" ]]; then
    echo "ERROR: Django application or virtual environment not found."
    exit 1
fi

# Create the evidence directory if necessary.
mkdir -p "$REPORT_DIR"

# Generate a timestamped evidence filename.
REPORT="$REPORT_DIR/customer-order-workload-commit-$(date +%Y%m%d_%H%M%S).txt"

# Run from the repository root to keep configuration and paths consistent.
cd "$REPO_ROOT"

# Display the workload settings before starting.
echo
echo "Mode       : COMMIT"
echo "Cycles     : $CYCLE_NO"
echo "Pause      : 0.25 seconds"
echo "Evidence   : $REPORT"
echo
echo "Generated orders will remain in PostgreSQL."
echo

# Execute the Django workload in commit mode and retain its output.
# pipefail ensures Python/Django errors are not hidden by tee.
"$PYTHON" "$MANAGE" \
    run_customer_order_workload \
    --cycles "$CYCLE_NO" \
    --pause 0.25 \
    --commit 2>&1 | tee "$REPORT"

# Report the evidence location after successful completion.
echo
echo "============================================"
echo " Committed workload completed"
echo "============================================"
echo "Workload evidence: $REPORT"
