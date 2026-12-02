#!/usr/bin/env bash
# =============================================================================
# runshore-v2-inhouse-list-filter-v1.sh   (INHOUSE: show Inhouse rows)
# RUN ON: Mac. One file: ui/frontend/src/components/observe/observeApi.js.
# listCustomerDatabases kept LIVE rows in CUSTOMER and DEMO rows everywhere else, so in INHOUSE every
# INHOUSE row was thrown away in the browser (the list was always empty, whatever the backend sent).
# Now INHOUSE keeps INHOUSE rows. Also fixes Inhouse Discover and Activity, which use the same list.
#   1. SHA check + backup; 2. install; 3. npm run build (failure restores); 4. rebuild + restart (asks).
# Changes no database or service.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAY="$REPO/tools/ui/payload/inhouse-list-filter-v1"
F=ui/frontend/src/components/observe/observeApi.js
EXPECT=ad764f8afe765f240acaa18885b03d1d2a9816f5ca1c0237593474f94d518328
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/inhouse-list-filter-v1-$TS.log"; mkdir -p "$(dirname "$LOG")"
BACKUP="$REPO/logs/backups/inhouse-list-filter-v1-$TS"
exec > >(tee "$LOG") 2>&1
run() { echo "+ $*"; "$@"; }
ask() { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
sha() { shasum -a 256 "$1" | cut -c1-64; }
APPLIED=0; OK=0
finish() { local rc=$?; if [ "$APPLIED" = 1 ] && [ "$OK" != 1 ] && [ "$rc" != 0 ]; then echo; echo "=== FAILED: restoring ==="; cat "$BACKUP/$F" > "$REPO/$F" && echo "  restored $F"; fi
  echo; echo "Log: ${LOG#$REPO/}"; command -v pbcopy >/dev/null && { sleep 0.3; pbcopy < "$LOG"; echo "(Output copied to clipboard.)"; }; }
trap finish EXIT

echo "=== 1. Check and back up ==="
[ -f "$PAY/$F" ] || { echo "  payload missing: $F. Nothing changed."; exit 1; }
s="$(sha "$REPO/$F")"
if [ "$s" = "$(sha "$PAY/$F")" ]; then echo "  $F: already the new version"
elif [ "$s" = "$EXPECT" ]; then echo "  $F: expected version (v2)"
else echo "  $F: changed since this installer was made. Nothing changed."; exit 1; fi
mkdir -p "$BACKUP/$(dirname "$F")"; cp -p "$REPO/$F" "$BACKUP/$F"; echo "  backup: ${BACKUP#$REPO/}"

echo; echo "=== 2. Install ==="; APPLIED=1
echo "+ payload/$F -> $F (file mode kept)"; cat "$PAY/$F" > "$REPO/$F"
grep -n 'want = mode === "inhouse"' "$REPO/$F"

echo; echo "=== 3. Checks ==="
cd "$REPO/ui/frontend"; echo "+ npm run build"; npm run build > /tmp/rs-inhouse-filter-build.log 2>&1 || { tail -20 /tmp/rs-inhouse-filter-build.log; exit 1; }; tail -2 /tmp/rs-inhouse-filter-build.log
OK=1; echo; echo "RESULT: installed and checked."

echo; echo "=== 4. Rebuild and restart RunShore ==="
if limactl list 2>/dev/null | grep -q 'runshore-linux.*Running'; then echo "  Lima VM runshore-linux is running: run limactl stop runshore-linux, then bash scripts/runtime/manage-stack.sh full"
elif ask "Rebuild and restart RunShore now (bash scripts/runtime/manage-stack.sh full)?"; then cd "$REPO"; run bash scripts/runtime/manage-stack.sh full || echo "  [WARN] the rebuild reported a problem (above)."
else echo "  Not rebuilt. Later: bash scripts/runtime/manage-stack.sh full"; fi
echo; echo "Then: reload the page (Cmd+R). INHOUSE > Databases shows smoke-mysql as Import failed, with Actions > Drop..."
