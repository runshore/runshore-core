#!/usr/bin/env bash
# =============================================================================
# runshore-v2-customer-scroll-all-v1.sh
# RUN ON: Mac. CUSTOMER workspace, every page: the Activity / Containers / Ask AI panel collapsed to
# nothing when the page above it was tall (Monitor, Discover, Assess), so nothing could scroll.
#   - The tab panel never gets smaller than 320 px; when a page plus the panel is taller than the
#     screen, that column scrolls (the page's own scroll box, already in place).
#   - Inside the panel the feed text scrolls (scroll-v3).
#   - The Activity page keeps its own full-height layout and does not get the tab panel (it would be cut off).
# 1. Back up 2 files. 2. Edit (anchors checked). 3. npm run build. Failure: files restored.
# Requires customer-feed-scroll-v3 first.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/customer-scroll-all-v1-$TS.log"; mkdir -p "$(dirname "$LOG")" "$REPO/logs/tmp"
BACKUP="$REPO/logs/backups/customer-scroll-all-v1-$TS"
exec > >(tee "$LOG") 2>&1
S=ui/frontend/src
CHANGED=($S/App.jsx $S/components/observe/ObserveWorkspace.jsx)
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
if grep -q 'runshore-customer-scroll-all' "$REPO/$S/App.jsx"; then echo "  already installed. Nothing changed."; OK=1; exit 0; fi
grep -q 'runshore-customer-feed-scroll-v3' "$REPO/$S/App.jsx" || { echo "  run tools/ui/runshore-v2-customer-feed-scroll-v3.sh first"; OK=1; exit 1; }
for f in "${CHANGED[@]}"; do mkdir -p "$BACKUP/$(dirname "$f")"; cp -p "$REPO/$f" "$BACKUP/$f"; echo "  backed up $f"; done

echo; echo "=== 2. Edit ==="
APPLIED=1
echo "+ python3: tab panel min height 320 px; not on the Activity page"
python3 - "$REPO/$S" <<'PY'
import sys, pathlib
root = pathlib.Path(sys.argv[1])
def edit(rel, old, new):
    p = root / rel; s = p.read_text()
    if s.count(old) != 1: sys.exit(f"  anchor found {s.count(old)}x in {rel}: {old[:70]!r}")
    p.write_text(s.replace(old, new)); print(f"  edited {rel}")
edit("App.jsx", 'centerTrack: { ...DEMO_PANEL_STYLES.centerTrack, minHeight: 0, flex: "1 1 0" },',
     'centerTrack: { ...DEMO_PANEL_STYLES.centerTrack, minHeight: "320px", flex: "1 1 0" }, /* runshore-customer-scroll-all: never collapses; the column scrolls */')
edit("components/observe/ObserveWorkspace.jsx",
     '{live && current !== "connect" ? liveBelow : null',
     '{live && current !== "connect" && current !== "activity" ? liveBelow : null /* runshore-customer-scroll-all: Activity has its own full-height layout */')
PY

echo; echo "=== 3. Checks ==="
cd "$REPO/ui/frontend"
echo "+ npm run build"
npm run build > "$REPO/logs/tmp/customer-scroll-all-build-$TS.txt" 2>&1 || { tail -20 "$REPO/logs/tmp/customer-scroll-all-build-$TS.txt"; exit 1; }
tail -2 "$REPO/logs/tmp/customer-scroll-all-build-$TS.txt"
OK=1
echo; echo "RESULT: installed and checked."
echo "Next: reload; check Databases, Discover, Assess, Monitor: the tab panel is at least 320 px, the column scrolls, the feed scrolls."
