#!/usr/bin/env bash
# =============================================================================
# runshore-v2-customer-tabs-width-v1.sh
# RUN ON: Mac. The Containers / Ask AI panel (customer-tabs-v1) ran under both the table and the
# Add database / Registration column. It now sits inside the table's column on the Databases page,
# so it is exactly as wide as the Customer databases table. Other CUSTOMER pages: unchanged (under the page).
#   1. Back up 2 files.  2. Edit (anchors checked).  3. npm run build.  Failure: files restored.
# The UI (Vite :5173) reloads by itself.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/customer-tabs-width-v1-$TS.log"; mkdir -p "$(dirname "$LOG")" "$REPO/logs/tmp"
BACKUP="$REPO/logs/backups/customer-tabs-width-v1-$TS"
exec > >(tee "$LOG") 2>&1
S=ui/frontend/src/components/observe
CHANGED=($S/CustomerDatabasesPanel.jsx $S/ObserveWorkspace.jsx)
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
if grep -q 'runshore-customer-tabs-width' "$REPO/$S/CustomerDatabasesPanel.jsx"; then echo "  already installed. Nothing changed."; OK=1; exit 0; fi
for f in "${CHANGED[@]}"; do mkdir -p "$BACKUP/$(dirname "$f")"; cp -p "$REPO/$f" "$BACKUP/$f"; echo "  backed up $f"; done

echo; echo "=== 2. Edit ==="
APPLIED=1
echo "+ python3: CustomerDatabasesPanel renders the tab panel in the table column; ObserveWorkspace passes it there"
python3 - "$REPO/$S" <<'PY'
import sys, pathlib
root = pathlib.Path(sys.argv[1])
def edit(rel, old, new, count=1):
    p = root / rel; s = p.read_text()
    if s.count(old) != count:
        sys.exit(f"  anchor found {s.count(old)}x (expected {count}) in {rel}: {old[:70]!r}")
    p.write_text(s.replace(old, new)); print(f"  edited {rel}")
C = "CustomerDatabasesPanel.jsx"
edit(C, "isToolRunning, headerActions = null }) {", "isToolRunning, headerActions = null, below = null }) {")
edit(C, "\n      </div>\n      {live && (\n        <div style={{ gridColumn: 2, gridRow: 1,",
        "\n      {below /* runshore-customer-tabs-width: the tab panel, as wide as the table */}\n      </div>\n      {live && (\n        <div style={{ gridColumn: 2, gridRow: 1,")
W = "ObserveWorkspace.jsx"
edit(W, "isToolRunning={isToolRunning} headerActions={live ? liveHeaderActions : null} />",
        "isToolRunning={isToolRunning} headerActions={live ? liveHeaderActions : null} below={live ? liveBelow : null} />")
edit(W, "{live ? liveBelow : null /* runshore-customer-tabs */}",
        "{live && current !== \"connect\" ? liveBelow : null /* runshore-customer-tabs: Databases puts it in the table column */}")
PY

echo; echo "=== 3. Checks ==="
cd "$REPO/ui/frontend"
echo "+ npm run build"
npm run build > "$REPO/logs/tmp/customer-tabs-width-build-$TS.txt" 2>&1 || { tail -20 "$REPO/logs/tmp/customer-tabs-width-build-$TS.txt"; exit 1; }
tail -2 "$REPO/logs/tmp/customer-tabs-width-build-$TS.txt"
OK=1
echo; echo "RESULT: installed and checked."
echo "Next: reload -> Customer -> Databases: the Containers / Ask AI panel is as wide as the table."
