#!/usr/bin/env bash
# =============================================================================
# runshore-v2-customer-feed-scroll-v2.sh
# RUN ON: Mac. CUSTOMER Databases: after scroll-v1 the TABLE shrank (and scrolled) while the feed
# still overflowed. The tab panel now starts from zero height and takes only the space left under the
# table (flex 1 1 0): the table keeps its rows, the feed scrolls inside the rest. DEMO unchanged.
#   1. Back up App.jsx.  2. Edit (anchor checked).  3. npm run build.  Failure: restored.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/customer-feed-scroll-v2-$TS.log"; mkdir -p "$(dirname "$LOG")" "$REPO/logs/tmp"
BACKUP="$REPO/logs/backups/customer-feed-scroll-v2-$TS"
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
if grep -q 'runshore-customer-feed-scroll-v2' "$REPO/$F"; then echo "  already installed. Nothing changed."; OK=1; exit 0; fi
mkdir -p "$BACKUP/$(dirname "$F")"; cp -p "$REPO/$F" "$BACKUP/$F"; echo "  backed up $F"

echo; echo "=== 2. Edit ==="
APPLIED=1
echo "+ python3: tab panel flex 1 1 0 (space under the table only)"
python3 - "$REPO/$F" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
old = 'centerTrack: { ...DEMO_PANEL_STYLES.centerTrack, minHeight: 0 },'
if s.count(old) != 1: sys.exit("  anchor not found once (run customer-feed-scroll-v1 first)")
s = s.replace(old, 'centerTrack: { ...DEMO_PANEL_STYLES.centerTrack, minHeight: 0, flex: "1 1 0" }, // runshore-customer-feed-scroll-v2')
open(p, "w").write(s); print("  edited", p.split("runshore-v2/")[-1])
PY

echo; echo "=== 3. Checks ==="
cd "$REPO/ui/frontend"
echo "+ npm run build"
npm run build > "$REPO/logs/tmp/customer-feed-scroll-v2-build-$TS.txt" 2>&1 || { tail -20 "$REPO/logs/tmp/customer-feed-scroll-v2-build-$TS.txt"; exit 1; }
tail -2 "$REPO/logs/tmp/customer-feed-scroll-v2-build-$TS.txt"
OK=1
echo; echo "RESULT: installed and checked."
echo "Next: reload: the table shows its rows; the feed scrolls inside the space below it."
