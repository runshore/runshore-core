#!/usr/bin/env bash
# =============================================================================
# runshore-v2-inhouse-import-v1.sh   (Inhouse phase 3: imports)
# RUN ON: Mac. INHOUSE restores customer dumps into RunShore-owned databases: one job per database,
# grouped by application; stages validate -> provision -> load -> verify; engine adapters under
# inhouse/import/<engine>/ (MySQL/Percona, PostgreSQL, MongoDB/PSMDB, SAP ASE 16.1). Privileged statements
# are removed from dumps and never run. Installing changes no database or service; imports run only when
# you click Restore in INHOUSE > Import.
#   1. SHA check + backup (3 changed); 2. copy payload (3 changed + 8 new);
#   3. bash -n, python compile, gofmt, go vet, go test (all routes), npm run build; failure restores all;
#   4. rebuild + restart (asks).
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAY="$REPO/tools/ui/payload/inhouse-import-v1"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/inhouse-import-v1-$TS.log"; mkdir -p "$(dirname "$LOG")"
BACKUP="$REPO/logs/backups/inhouse-import-v1-$TS"
exec > >(tee "$LOG") 2>&1
CHANGED=(ui/backend/routes/register.go ui/frontend/src/components/inhouse/InhouseImportPanel.jsx ui/frontend/src/components/inhouse/dumpVersions.js)
NEW=(ui/backend/routes/inhouse_imports.go ui/backend/routes/inhouse_imports_test.go inhouse/import/lib/imp.sh inhouse/import/lib/sanitize.py inhouse/import/mysql/import.sh inhouse/import/postgresql/import.sh inhouse/import/mongodb/import.sh inhouse/import/sybase/import.sh)
expect() { case "$1" in
  ui/backend/routes/register.go) echo bfb9119ae9f0f61c75ea7778b6590fadde58933ff69890b6daa26823630a1217;;
  ui/frontend/src/components/inhouse/InhouseImportPanel.jsx) echo 55f5cf8ddf113e32160b297ae9f01f3a4c449dafa34c33c81411c232406dcbb5;;
  ui/frontend/src/components/inhouse/dumpVersions.js) echo 1a982b8360e10a5ae24b9448dab779ed28f572a5f90e98fe0e51e236e40c683d;;
  *) echo none;; esac; }
run() { echo "+ $*"; "$@"; }
ask() { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
sha() { shasum -a 256 "$1" | cut -c1-64; }
APPLIED=0; OK=0
restore() { echo; echo "=== FAILED: restoring ==="; for f in "${CHANGED[@]}"; do cp -p "$BACKUP/$f" "$REPO/$f" && echo "  restored $f"; done; for f in "${NEW[@]}"; do rm -f "$REPO/$f" && echo "  removed $f"; done; }
finish() { local rc=$?; if [ "$APPLIED" = 1 ] && [ "$OK" != 1 ] && [ "$rc" != 0 ]; then restore; fi; echo; echo "Log: ${LOG#$REPO/}"; command -v pbcopy >/dev/null && { sleep 0.3; pbcopy < "$LOG"; echo "(Output copied to clipboard.)"; }; }
trap finish EXIT
echo "=== 1. Check and back up ==="
for f in "${CHANGED[@]}"; do s="$(sha "$REPO/$f")"
  if [ "$s" = "$(sha "$PAY/$f")" ]; then echo "  $f: already the new version"
  elif [ "$s" = "$(expect "$f")" ]; then echo "  $f: expected version"
  else echo "  $f: changed since this installer was made. Nothing changed."; exit 1; fi; done
for f in "${CHANGED[@]}" "${NEW[@]}"; do [ -f "$PAY/$f" ] || { echo "  payload missing: $f. Nothing changed."; exit 1; }; done
for f in "${CHANGED[@]}"; do mkdir -p "$BACKUP/$(dirname "$f")"; cp -p "$REPO/$f" "$BACKUP/$f"; done; echo "  backup: ${BACKUP#$REPO/}"
echo; echo "=== 2. Install ==="; APPLIED=1
for f in "${CHANGED[@]}" "${NEW[@]}"; do echo "+ cp payload/$f"; mkdir -p "$REPO/$(dirname "$f")"; cp -p "$PAY/$f" "$REPO/$f"; done
echo; echo "=== 3. Checks ==="
for f in "${NEW[@]}"; do case "$f" in *.sh) run bash -n "$REPO/$f";; *.py) run python3 -m py_compile "$REPO/$f";; esac; done
cd "$REPO/ui/backend"
echo "+ gofmt -l (installed Go files)"; BAD="$(gofmt -l routes/register.go routes/inhouse_imports.go routes/inhouse_imports_test.go)"; [ -z "$BAD" ] || { echo "  not formatted: $BAD"; exit 1; }
run go vet ./routes/
run go test -count=1 ./routes/
cd "$REPO/ui/frontend"; echo "+ npm run build"; npm run build > /tmp/rs-inhouse-build.log 2>&1 || { tail -20 /tmp/rs-inhouse-build.log; exit 1; }; tail -2 /tmp/rs-inhouse-build.log
OK=1; echo; echo "RESULT: installed and checked."
echo; echo "=== 4. Rebuild and restart RunShore ==="
if limactl list 2>/dev/null | grep -q 'runshore-linux.*Running'; then echo "  Lima VM runshore-linux is running: run limactl stop runshore-linux, then bash scripts/runtime/manage-stack.sh full"
elif ask "Rebuild and restart RunShore now (bash scripts/runtime/manage-stack.sh full)?"; then cd "$REPO"; run bash scripts/runtime/manage-stack.sh full || echo "  [WARN] the rebuild reported a problem (above)."
else echo "  Not rebuilt. Later: bash scripts/runtime/manage-stack.sh full"; fi
echo; echo "Then: INHOUSE > Import: choose a dump, fill Customer / Application / name, Restore. Each import gets its own instance in namespace inhouse."
