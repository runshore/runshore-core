#!/usr/bin/env bash
# =============================================================================
# runshore-v2-cdb-splunk-ui-v1.sh
# RUN ON: Mac. Splunk would not register customer databases: the Customer Databases panel still
# allowed only PMM and New Relic for customer rows ("registration ... not available yet"), so the
# request never reached the backend. This lets Splunk through (it has adapters since cdb-splunk-v1).
#   1. Back up the 2 files.  2. Edit (anchors checked).  3. npm run build.  Failure: files restored.
# The UI (Vite :5173) reloads by itself; no backend restart needed.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/cdb-splunk-ui-v1-$TS.log"; mkdir -p "$(dirname "$LOG")"
BACKUP="$REPO/logs/backups/cdb-splunk-ui-v1-$TS"
exec > >(tee "$LOG") 2>&1
CHANGED=(ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx ui/frontend/src/components/shared/obsTools.js)
OK=0; APPLIED=0
on_exit() {
  if [ "$APPLIED" = 1 ] && [ "$OK" = 0 ]; then
    echo; echo "=== FAILED: restoring the files ==="
    for f in "${CHANGED[@]}"; do cp -p "$BACKUP/$f" "$REPO/$f" && echo "  restored $f"; done
  fi
  echo; echo "Log: ${LOG#$REPO/}"
  sleep 1; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(Output copied to clipboard.)"
}
trap on_exit EXIT

echo "=== 1. Back up ==="
if grep -q '\["pmm", "newrelic", "splunk"\].includes(tool.id)' "$REPO/${CHANGED[0]}"; then
  echo "  already installed. Nothing changed."; OK=1; exit 0
fi
for f in "${CHANGED[@]}"; do mkdir -p "$BACKUP/$(dirname "$f")"; cp -p "$REPO/$f" "$BACKUP/$f"; echo "  backed up $f"; done

echo; echo "=== 2. Edit ==="
APPLIED=1
echo "+ python3: customer rows may register with PMM, New Relic and Splunk"
python3 - "$REPO" <<'PY'
import sys, pathlib
root = pathlib.Path(sys.argv[1])
def edit(rel, old, new):
    p = root / rel; s = p.read_text()
    if s.count(old) != 1:
        sys.exit(f"  anchor not found exactly once in {rel}: {old[:60]!r}")
    p.write_text(s.replace(old, new)); print(f"  edited {rel}")
edit("ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx",
     'if (customerRow && !["pmm", "newrelic"].includes(tool.id)) { // runshore-cdb-tools: PMM and New Relic have adapters',
     'if (customerRow && !["pmm", "newrelic", "splunk"].includes(tool.id)) { // runshore-cdb-tools: PMM, New Relic and Splunk have adapters')
edit("ui/frontend/src/components/shared/obsTools.js",
     "(PMM and New Relic have remote adapters; Splunk not yet).",
     "(PMM, New Relic and Splunk have remote adapters).")
PY

echo; echo "=== 3. Checks ==="
cd "$REPO/ui/frontend"
echo "+ npm run build"
npm run build > "$REPO/logs/tmp/cdb-splunk-ui-build-$TS.txt" 2>&1 || { tail -20 "$REPO/logs/tmp/cdb-splunk-ui-build-$TS.txt"; exit 1; }
tail -2 "$REPO/logs/tmp/cdb-splunk-ui-build-$TS.txt"
OK=1
echo; echo "RESULT: installed and checked."
echo "Next: reload the page, Customer -> Databases -> a row's P/N/S squares -> tick Splunk -> Apply."
echo "If Register fails, paste this script's output and the Registration panel's lines."
