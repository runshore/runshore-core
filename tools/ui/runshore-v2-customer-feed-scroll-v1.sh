#!/usr/bin/env bash
# =============================================================================
# runshore-v2-customer-feed-scroll-v1.sh
# RUN ON: Mac. CUSTOMER Databases: the Activity / Containers feed was cut off at the bottom and did
# not scroll (its text box is a fixed 340 px, taller than the space left under the table).
# CUSTOMER's tab panel now gets styles that make the feed fill the space it has and scroll inside it.
# DEMO is unchanged (its own styles are not touched).
#   1. Back up App.jsx.  2. Edit (anchor checked).  3. npm run build.  Failure: restored.
# The UI (Vite :5173) reloads by itself.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/customer-feed-scroll-v1-$TS.log"; mkdir -p "$(dirname "$LOG")" "$REPO/logs/tmp"
BACKUP="$REPO/logs/backups/customer-feed-scroll-v1-$TS"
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
if grep -q 'runshore-customer-feed-scroll' "$REPO/$F"; then echo "  already installed. Nothing changed."; OK=1; exit 0; fi
mkdir -p "$BACKUP/$(dirname "$F")"; cp -p "$REPO/$F" "$BACKUP/$F"; echo "  backed up $F"

echo; echo "=== 2. Edit ==="
APPLIED=1
echo "+ python3: CUSTOMER tab panel styles: feed fills its space and scrolls"
python3 - "$REPO/$F" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
old = '<DiscoveryPanel tabs={["ACTIVITY", "CONTAINERS", "ASK AI"]} hideActions styles={DEMO_PANEL_STYLES}'
if s.count(old) != 1: sys.exit("  anchor not found once")
new = ('<DiscoveryPanel tabs={["ACTIVITY", "CONTAINERS", "ASK AI"]} hideActions styles={{ /* runshore-customer-feed-scroll */\n'
       '              ...DEMO_PANEL_STYLES,\n'
       '              centerTrack: { ...DEMO_PANEL_STYLES.centerTrack, minHeight: 0 },\n'
       '              panel: { ...DEMO_PANEL_STYLES.panel, display: "flex", flexDirection: "column" },\n'
       '              terminalBody: { ...(DEMO_PANEL_STYLES.terminalBody || {}), flex: "1 1 auto", minHeight: 0, display: "flex", flexDirection: "column" },\n'
       '              terminalStream: { ...DEMO_PANEL_STYLES.terminalStream, maxHeight: "none", flex: "1 1 auto", minHeight: 0, overflowY: "auto" },\n'
       '            }}')
s = s.replace(old, new)
open(p, "w").write(s); print("  edited", p.split("runshore-v2/")[-1])
PY

echo; echo "=== 3. Checks ==="
cd "$REPO/ui/frontend"
echo "+ npm run build"
npm run build > "$REPO/logs/tmp/customer-feed-scroll-build-$TS.txt" 2>&1 || { tail -20 "$REPO/logs/tmp/customer-feed-scroll-build-$TS.txt"; exit 1; }
tail -2 "$REPO/logs/tmp/customer-feed-scroll-build-$TS.txt"
OK=1
echo; echo "RESULT: installed and checked."
echo "Next: reload -> Customer -> Databases -> Test connection: the Activity feed scrolls to the last line."
