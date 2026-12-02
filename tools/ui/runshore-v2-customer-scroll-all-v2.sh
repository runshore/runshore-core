#!/usr/bin/env bash
# =============================================================================
# runshore-v2-customer-scroll-all-v2.sh
# RUN ON: Mac. CUSTOMER workspace:
#   - Discover / Assess / Monitor: the Activity / Containers / Ask AI panel sat at the bottom, collapsed
#     to its tab buttons (not usable). It is removed from those pages: they show their own content and
#     scroll as before. The panel stays on Databases (its own column, under the table).
#   - Databases: the panel's 320 px minimum now applies (DiscoveryPanel set minHeight 0 after it and
#     overrode it); the column scrolls if needed, the feed scrolls inside.
# 1. Back up 2 files. 2. Edit (anchors checked). 3. npm run build. Failure: files restored.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/customer-scroll-all-v2-$TS.log"; mkdir -p "$(dirname "$LOG")" "$REPO/logs/tmp"
BACKUP="$REPO/logs/backups/customer-scroll-all-v2-$TS"
exec > >(tee "$LOG") 2>&1
S=ui/frontend/src
CHANGED=($S/components/DiscoveryPanel.jsx $S/components/observe/ObserveWorkspace.jsx)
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
if grep -q 'runshore-customer-scroll-all-v2' "$REPO/$S/components/DiscoveryPanel.jsx"; then echo "  already installed. Nothing changed."; OK=1; exit 0; fi
for f in "${CHANGED[@]}"; do mkdir -p "$BACKUP/$(dirname "$f")"; cp -p "$REPO/$f" "$BACKUP/$f"; echo "  backed up $f"; done

echo; echo "=== 2. Edit ==="
APPLIED=1
echo "+ python3: tab panel only on Databases; its min height is honoured"
python3 - "$REPO/$S" <<'PY'
import sys, pathlib
root = pathlib.Path(sys.argv[1])
def edit(rel, old, new):
    p = root / rel; s = p.read_text()
    if s.count(old) != 1: sys.exit(f"  anchor found {s.count(old)}x in {rel}: {old[:70]!r}")
    p.write_text(s.replace(old, new)); print(f"  edited {rel}")
edit("components/DiscoveryPanel.jsx",
     '<section style={{ ...styles.centerTrack, position: "relative", display: "flex", flexDirection: "column", gap: "16px", minHeight: 0 }}>',
     '<section style={{ ...styles.centerTrack, position: "relative", display: "flex", flexDirection: "column", gap: "16px", minHeight: styles.centerTrack?.minHeight ?? 0 /* runshore-customer-scroll-all-v2 */ }}>')
edit("components/observe/ObserveWorkspace.jsx",
     '{live && current !== "connect" && current !== "activity" ? liveBelow : null',
     '{false ? liveBelow : null /* runshore-customer-scroll-all-v2: the tab panel is on Databases only */')
PY

echo; echo "=== 3. Checks ==="
cd "$REPO/ui/frontend"
echo "+ npm run build"
npm run build > "$REPO/logs/tmp/customer-scroll-all-v2-build-$TS.txt" 2>&1 || { tail -20 "$REPO/logs/tmp/customer-scroll-all-v2-build-$TS.txt"; exit 1; }
tail -2 "$REPO/logs/tmp/customer-scroll-all-v2-build-$TS.txt"
OK=1
echo; echo "RESULT: installed and checked."
echo "Next: reload; Discover / Assess / Monitor: own content only, scrolls; Databases: tab panel usable, feed scrolls."
