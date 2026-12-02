#!/usr/bin/env bash
# =============================================================================
# runshore-v2-inhouse-v3a1.sh   (Inhouse v3a1: Database servers in the Activity feed, smaller text)
# RUN ON: Mac. INHOUSE > Databases > Database servers now reports every action (Plan, Create server,
# Stop, Start, Drop) to the Activity Discovery feed, like every other panel: "running" at once, then the
# checks and the adapter's full server log when the server settles (Copy Log works). Feed entries in
# INHOUSE are labelled INHOUSE (were CUSTOMER). New: GET /api/v1/inhouse/servers/:id/log (a dropped
# server's log is kept in runtime/inhouse/servers-dropped/). The panel's text, fields and buttons are
# reduced to match the middle panel (fields use the Add database style). Changes no database or service.
#   1. SHA check + backup (5 changed); 2. copy payload;
#   3. gofmt (changed Go files), go vet, go test (all routes), npm run build;
#      any failure restores everything; 4. rebuild + restart (asks).
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAY="$REPO/tools/ui/payload/inhouse-v3a1"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/inhouse-v3a1-$TS.log"; mkdir -p "$(dirname "$LOG")"
BACKUP="$REPO/logs/backups/inhouse-v3a1-$TS"
exec > >(tee "$LOG") 2>&1
CHANGED=(ui/frontend/src/App.jsx ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx ui/frontend/src/components/inhouse/InhouseServersPanel.jsx ui/backend/routes/inhouse_servers.go ui/backend/routes/inhouse_servers_test.go)
expect() { case "$1" in
  ui/frontend/src/App.jsx) echo 688f9cbe7eb046e2fa78a0fb60ed8b8c2f2b077d1f5d0744641de647e98cc18d;;
  ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx) echo c70758c7effddad96e46d15a38d955e3f30c40b28f9adcb46baca36a9c09ac61;;
  ui/frontend/src/components/inhouse/InhouseServersPanel.jsx) echo d9f3abde76e997ef4f65b2f2c92a2ee14fd340a72f8f886c04fc2f9cbac9ef77;;
  ui/backend/routes/inhouse_servers.go) echo ae24df9f0135c6e458483f6a253386ad3b8f2a9afbaf0efb95212d8f63a045a5;;
  ui/backend/routes/inhouse_servers_test.go) echo 58bf9419123d0202fe25fa529d67261ea0d6151f0e181fd2b61c4e0cf4a7bad5;;
  *) echo none;; esac; }
run() { echo "+ $*"; "$@"; }
ask() { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
sha() { shasum -a 256 "$1" | cut -c1-64; }
APPLIED=0; OK=0
restore() { echo; echo "=== FAILED: restoring ==="; for f in "${CHANGED[@]}"; do cat "$BACKUP/$f" > "$REPO/$f" && echo "  restored $f"; done; }
finish() { local rc=$?; if [ "$APPLIED" = 1 ] && [ "$OK" != 1 ] && [ "$rc" != 0 ]; then restore; fi; echo; echo "Log: ${LOG#$REPO/}"; command -v pbcopy >/dev/null && { sleep 0.3; pbcopy < "$LOG"; echo "(Output copied to clipboard.)"; }; }
trap finish EXIT

echo "=== 1. Check and back up ==="
for f in "${CHANGED[@]}"; do [ -f "$PAY/$f" ] || { echo "  payload missing: $f. Nothing changed."; exit 1; }; done
for f in "${CHANGED[@]}"; do s="$(sha "$REPO/$f")"
  if [ "$s" = "$(sha "$PAY/$f")" ]; then echo "  $f: already the new version"
  elif [ "$s" = "$(expect "$f")" ]; then echo "  $f: expected version"
  else echo "  $f: changed since this installer was made. Nothing changed."; exit 1; fi; done
for f in "${CHANGED[@]}"; do mkdir -p "$BACKUP/$(dirname "$f")"; cp -p "$REPO/$f" "$BACKUP/$f"; done; echo "  backup: ${BACKUP#$REPO/}"

echo; echo "=== 2. Install ==="; APPLIED=1
for f in "${CHANGED[@]}"; do echo "+ payload/$f -> $f (file mode kept)"; cat "$PAY/$f" > "$REPO/$f"; done

echo; echo "=== 3. Checks ==="
cd "$REPO/ui/backend"
GO_FILES=(); for f in "${CHANGED[@]}"; do case "$f" in ui/backend/*.go) GO_FILES+=("${f#ui/backend/}");; esac; done
echo "+ gofmt -l ${GO_FILES[*]}"; BAD="$(gofmt -l "${GO_FILES[@]}")"; [ -z "$BAD" ] || { echo "  not formatted: $BAD"; exit 1; }
run go vet ./routes/
run go test -count=1 ./routes/
cd "$REPO/ui/frontend"; echo "+ npm run build"; npm run build > /tmp/rs-inhouse-v3a1-build.log 2>&1 || { tail -20 /tmp/rs-inhouse-v3a1-build.log; exit 1; }; tail -2 /tmp/rs-inhouse-v3a1-build.log
OK=1; echo; echo "RESULT: installed and checked."

echo; echo "=== 4. Rebuild and restart RunShore ==="
if limactl list 2>/dev/null | grep -q 'runshore-linux.*Running'; then echo "  Lima VM runshore-linux is running: run limactl stop runshore-linux, then bash scripts/runtime/manage-stack.sh full"
elif ask "Rebuild and restart RunShore now (bash scripts/runtime/manage-stack.sh full)?"; then cd "$REPO"; run bash scripts/runtime/manage-stack.sh full || echo "  [WARN] the rebuild reported a problem (above)."
else echo "  Not rebuilt. Later: bash scripts/runtime/manage-stack.sh full"; fi
echo
echo "Then: reload the page (Cmd+R). INHOUSE > Databases > Database servers: press Plan (or Stop/Start on"
echo "smoke-mysql-8-0). The Activity Discovery feed (below the table) shows it running, then the checks and the"
echo "server log; the feed's run list labels it INHOUSE."
