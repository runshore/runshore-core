#!/usr/bin/env bash
# platform/lib/insights.sh <database> <scope>  (dbplat-insights) -- run by the DATABASE
# panel's Insights > Report through the backend (POST /api/v1/insights/:platform).
# Read-only report: platform/lib/workload_insights.py. Saved under runtime/evidence/insights/.
ROOT_DIR="${ROOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
export ROOT_DIR
echo "=================================================="
echo " INSIGHTS: ${1:-?} on ${2:-?}"
echo "=================================================="
python3 -I "${ROOT_DIR}/platform/lib/workload_insights.py" "$@"
rc=$?
# dbplat-workload-report: then the Workload Report data from the last saved workload run
# (runtime/evidence/reports/; reuses the tool readings above). Never changes Insights' result.
if [ "$rc" = 0 ] && [ -f "${ROOT_DIR}/platform/lib/workload_report.py" ]; then
    echo
    python3 -I "${ROOT_DIR}/platform/lib/workload_report.py" "$@" --tools-from-insights \
        || echo "[WARN] Workload Report data could not be built (the Insights report above is complete)"
fi
echo
[ "$rc" = 0 ] && echo "Status: success" || echo "Status: failed"
exit "$rc"
