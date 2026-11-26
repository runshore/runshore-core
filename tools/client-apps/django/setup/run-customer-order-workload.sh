#!/usr/bin/env bash

# Run the Django Customer Order workload against the configured PostgreSQL
# database and retain a timestamped execution report as assessment evidence.

# Stop on errors, undefined variables, and failed commands in pipelines.
set -euo pipefail

# Resolve the repository root from this script's location.
# This allows the script to run from any working directory.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

# Define the Django application and its Python virtual environment.
DJANGO_DIR="$REPO_ROOT/tools/client-apps/django/application"
PYTHON="$DJANGO_DIR/venv/bin/python"
MANAGE="$DJANGO_DIR/manage.py"

# Define the assessment evidence directory.
REPORT_DIR="$REPO_ROOT/runtime/assessments/django"

# Ask the user how many workload cycles to execute.
echo
echo "============================================"
echo " RunShore Customer Order Workload"
echo "============================================"
echo
read -r -p "Enter number of workload cycles: " CYCLE_NO

# Reject empty, non-numeric, or zero cycle counts.
if [[ ! "$CYCLE_NO" =~ ^[1-9][0-9]*$ ]]; then
    echo "ERROR: Enter a positive whole number of cycles."
    exit 1
fi

# Confirm that the Django application and virtual environment exist.
if [[ ! -x "$PYTHON" ]]; then
    echo "ERROR: Django Python environment not found: $PYTHON"
    exit 1
fi

if [[ ! -f "$MANAGE" ]]; then
    echo "ERROR: Django manage.py not found: $MANAGE"
    exit 1
fi

# Create the evidence directory if it does not already exist.
mkdir -p "$REPORT_DIR"

# Generate a unique timestamped report filename for this execution.
REPORT="$REPORT_DIR/customer-order-workload-$(date +%Y%m%d_%H%M%S).txt"

# Move to the repository root so Django and its supporting configuration
# resolve paths consistently.
cd "$REPO_ROOT"

# Display the workload configuration before execution.
echo
echo "Repository : $REPO_ROOT"
echo "Cycles     : $CYCLE_NO"
echo "Pause      : 0.25 seconds"
echo "Evidence   : $REPORT"
echo
echo "Starting Customer Order workload..."
echo

# Execute the Django management command.
# Pipe output to the terminal and the timestamped evidence report.
# pipefail ensures a Python/Django failure is not hidden by tee.
"$PYTHON" "$MANAGE" \
    run_customer_order_workload \
    --cycles "$CYCLE_NO" \
    --pause 0.25 2>&1 | tee "$REPORT"

# Report the evidence location after successful completion.
echo
echo "============================================"
echo " Workload completed successfully"
echo "============================================"
echo "Workload evidence: $REPORT"
