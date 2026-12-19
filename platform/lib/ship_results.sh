#!/usr/bin/env bash
# platform/lib/ship_results.sh  (dbplat-results-ship) -- results ledger + send to every
# deployed monitoring tool (platform/lib/ship_results.py). One at a time; log:
# runtime/state/results/ship.log. Run by the backend after every action and by DEPLOY.
ROOT_DIR="${ROOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
STATE="${ROOT_DIR}/runtime/state/results"
mkdir -p "${STATE}"
LOCK="${STATE}/ship.lock"
if ! mkdir "${LOCK}" 2>/dev/null; then
  # another run is busy; a lock older than 10 minutes is left over from a crash
  if [ -n "$(find "${LOCK}" -maxdepth 0 -mmin +10 2>/dev/null)" ]; then rmdir "${LOCK}" 2>/dev/null; mkdir "${LOCK}" 2>/dev/null || exit 0
  else exit 0; fi
fi
trap 'rmdir "${LOCK}" 2>/dev/null' EXIT
[ -f "${STATE}/ship.log" ] && [ "$(wc -c < "${STATE}/ship.log")" -gt 1048576 ] && : > "${STATE}/ship.log"
{ echo "== $(date '+%Y-%m-%d %H:%M:%S')"; ROOT_DIR="${ROOT_DIR}" python3 -I "${ROOT_DIR}/platform/lib/ship_results.py" "$@"; } 2>&1 | tee -a "${STATE}/ship.log"
exit "${PIPESTATUS[0]}"
