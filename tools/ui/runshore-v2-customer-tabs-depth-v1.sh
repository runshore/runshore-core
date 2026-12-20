#!/usr/bin/env bash
# =============================================================================
# runshore-v2-customer-tabs-depth-v1.sh
# RUN ON: Mac. CUSTOMER Databases: the Containers / Ask AI panel was squeezed to one visible row
# because every page ends level with the bottom of the menu (runshore-depth). The Databases page
# now grows below the menu (same exception as Activity), so the feed shows about ten rows.
#   1. Back up ObserveWorkspace.jsx.  2. Edit (anchors checked).  3. npm run build.  Failure: restored.
# The UI (Vite :5173) reloads by itself.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/customer-tabs-depth-v1-$TS.log"; mkdir -p "$(dirname "$LOG")" "$REPO/logs/tmp"
BACKUP="$REPO/logs/backups/customer-tabs-depth-v1-$TS"
exec > >(tee "$LOG") 2>&1
F=ui/frontend/src/components/observe/ObserveWorkspace.jsx
OK=0; APPLIED=0
on_exit() {
  if [ "$APPLIED" = 1 ] && [ "$OK" = 0 ]; then echo; echo "=== FAILED: restoring ==="; cp -p "$BACKUP/$F" "$REPO/$F" && echo "  restored $F"; fi
  echo; echo "Log: ${LOG#$REPO/}"
  sleep 1; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(Output copied to clipboard.)"
}
trap on_exit EXIT

echo "=== 1. Back up ==="
if grep -q 'runshore-customer-tabs-depth' "$REPO/$F"; then echo "  already installed. Nothing changed."; OK=1; exit 0; fi
mkdir -p "$BACKUP/$(dirname "$F")"; cp -p "$REPO/$F" "$BACKUP/$F"; echo "  backed up $F"

echo; echo "=== 2. Edit ==="
APPLIED=1
echo "+ python3: CUSTOMER Databases with the tab panel is not cut at the menu's depth"
python3 - "$REPO/$F" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
def edit(old, new):
    global s
    if s.count(old) != 1: sys.exit(f"  anchor found {s.count(old)}x: {old[:70]!r}")
    s = s.replace(old, new)
edit('  const fullHeight = current === "activity" && !embeds;\n',
     '  const fullHeight = current === "activity" && !embeds;\n'
     '  const grows = live && current === "connect" && Boolean(liveBelow); // runshore-customer-tabs-depth: Databases + tab panel grows below the menu\n')
edit('className={fullHeight ? undefined : "rs-depth-area"}', 'className={fullHeight || grows ? undefined : "rs-depth-area"}')
edit('className={fullHeight ? undefined : "rs-depth-fill"}', 'className={fullHeight || grows ? undefined : "rs-depth-fill"}')
open(p, "w").write(s); print("  edited", p.split("runshore-v2/")[-1])
PY

echo; echo "=== 3. Checks ==="
cd "$REPO/ui/frontend"
echo "+ npm run build"
npm run build > "$REPO/logs/tmp/customer-tabs-depth-build-$TS.txt" 2>&1 || { tail -20 "$REPO/logs/tmp/customer-tabs-depth-build-$TS.txt"; exit 1; }
tail -2 "$REPO/logs/tmp/customer-tabs-depth-build-$TS.txt"
OK=1
echo; echo "RESULT: installed and checked."
echo "Next: reload -> Customer -> Databases: the Containers feed shows about ten rows (page scrolls)."
