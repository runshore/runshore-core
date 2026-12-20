#!/usr/bin/env bash
# =============================================================================
# runshore-v2-customer-feed-scroll-v3.sh
# RUN ON: Mac. CUSTOMER Databases: the Activity Discovery Feed still did not scroll. The feed's
# panelBody wrapper had no minHeight 0, so it grew to its content instead of the space left.
# CUSTOMER's tab panel styles now size every layer to the space it gets (flex 1 1 0, minHeight 0);
# the text box scrolls. DEMO unchanged.
#   1. Back up App.jsx.  2. Edit (anchors checked).  3. npm run build.  Failure: restored.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/customer-feed-scroll-v3-$TS.log"; mkdir -p "$(dirname "$LOG")" "$REPO/logs/tmp"
BACKUP="$REPO/logs/backups/customer-feed-scroll-v3-$TS"
exec > >(tee "$LOG") 2>&1
F=ui/frontend/src/App.jsx
OK=0; APPLIED=0
on_exit() {
  if [ "$APPLIED" = 1 ] && [ "$OK" = 0 ]; then echo; echo "=== FAILED: restoring ==="; cp -p "$BACKUP/$F" "$REPO/$F" && echo "  restored $F"; fi
  echo; echo "Log: ${LOG#$REPO/}"
  sleep 1; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(Output copied to clipboard.)"
}
trap on_exit EXIT

echo "=== 1. Back up ==="
if grep -q 'runshore-customer-feed-scroll-v3' "$REPO/$F"; then echo "  already installed. Nothing changed."; OK=1; exit 0; fi
mkdir -p "$BACKUP/$(dirname "$F")"; cp -p "$REPO/$F" "$BACKUP/$F"; echo "  backed up $F"

echo; echo "=== 2. Edit ==="
APPLIED=1
echo "+ python3: panelBody, terminalBody, terminalStream sized to the space left; text box scrolls"
python3 - "$REPO/$F" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
def edit(old, new):
    global s
    if s.count(old) != 1: sys.exit(f"  anchor found {s.count(old)}x: {old[:70]!r}")
    s = s.replace(old, new)
edit('              panel: { ...DEMO_PANEL_STYLES.panel, display: "flex", flexDirection: "column" },\n',
     '              panel: { ...DEMO_PANEL_STYLES.panel, display: "flex", flexDirection: "column" },\n'
     '              panelBody: { ...(DEMO_PANEL_STYLES.panelBody || {}), flex: "1 1 0", minHeight: 0, display: "flex", flexDirection: "column" }, // runshore-customer-feed-scroll-v3\n')
edit('terminalBody: { ...(DEMO_PANEL_STYLES.terminalBody || {}), flex: "1 1 auto", minHeight: 0,',
     'terminalBody: { ...(DEMO_PANEL_STYLES.terminalBody || {}), flex: "1 1 0", minHeight: 0,')
edit('terminalStream: { ...DEMO_PANEL_STYLES.terminalStream, maxHeight: "none", flex: "1 1 auto", minHeight: 0, overflowY: "auto" },',
     'terminalStream: { ...DEMO_PANEL_STYLES.terminalStream, maxHeight: "none", flex: "1 1 0", minHeight: 0, overflowY: "auto" },')
open(p, "w").write(s); print("  edited", p.split("runshore-v2/")[-1])
PY

echo; echo "=== 3. Checks ==="
cd "$REPO/ui/frontend"
echo "+ npm run build"
npm run build > "$REPO/logs/tmp/customer-feed-scroll-v3-build-$TS.txt" 2>&1 || { tail -20 "$REPO/logs/tmp/customer-feed-scroll-v3-build-$TS.txt"; exit 1; }
tail -2 "$REPO/logs/tmp/customer-feed-scroll-v3-build-$TS.txt"
OK=1
echo; echo "RESULT: installed and checked."
echo "Next: reload -> Test connection: the Activity Discovery Feed scrolls to the last line."
