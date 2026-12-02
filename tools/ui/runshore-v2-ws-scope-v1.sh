#!/usr/bin/env bash
# =============================================================================
# runshore-v2-ws-scope-v1.sh   (Inhouse phase 1: workspace ownership, guardrails G1/G2)
# RUN ON: Mac. Adds the owner "inhouse" (context INHOUSE) and the ?workspace= check: a request that
# names its workspace sees and acts on that workspace's databases only. Calls without ?workspace=
# (scripts, installers) behave as before. No database or service is changed.
#   1. SHA check + backup of the 2 files changed; 2. copy payload (2 changed + 2 new);
#   3. gofmt, go vet, go test; any failure restores everything; 4. rebuild + restart (asks).
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAY="$REPO/tools/ui/payload/ws-scope-v1"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/ws-scope-v1-$TS.log"; mkdir -p "$(dirname "$LOG")"
BACKUP="$REPO/logs/backups/ws-scope-v1-$TS"
exec > >(tee "$LOG") 2>&1
CHANGED=(ui/backend/routes/db_permissions.go ui/backend/routes/observe_customer_databases.go)
NEW=(ui/backend/routes/workspace_scope.go ui/backend/routes/workspace_scope_test.go)
expect() { case "$1" in ui/backend/routes/db_permissions.go) echo 03843f95d6b85b4c585166cddaa94846152b345a73873c61be41737e09c46ce2;; ui/backend/routes/observe_customer_databases.go) echo add784c192608d0d7b21bfbf3a8c5a9ad1d875d2d72fe4f45da6a2babe6ad6a6;; *) echo none;; esac; }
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
for f in "${CHANGED[@]}"; do mkdir -p "$BACKUP/$(dirname "$f")"; cp -p "$REPO/$f" "$BACKUP/$f"; done; echo "  backup: ${BACKUP#$REPO/}"
echo; echo "=== 2. Install ==="; APPLIED=1
for f in "${CHANGED[@]}" "${NEW[@]}"; do echo "+ cp payload/$f"; cp -p "$PAY/$f" "$REPO/$f"; done
echo; echo "=== 3. Checks ==="; cd "$REPO/ui/backend"
echo "+ gofmt -l (installed files)"; BAD="$(gofmt -l routes/db_permissions.go routes/observe_customer_databases.go routes/workspace_scope.go routes/workspace_scope_test.go)"; [ -z "$BAD" ] || { echo "  not formatted: $BAD"; exit 1; }
run go vet ./routes/
run go test -count=1 ./routes/
OK=1; echo; echo "RESULT: installed and checked (all routes tests)."
echo; echo "=== 4. Rebuild and restart RunShore ==="
if limactl list 2>/dev/null | grep -q 'runshore-linux.*Running'; then echo "  Lima VM runshore-linux is running: run limactl stop runshore-linux, then bash scripts/runtime/manage-stack.sh full"
elif ask "Rebuild and restart RunShore now (bash scripts/runtime/manage-stack.sh full)?"; then cd "$REPO"; run bash scripts/runtime/manage-stack.sh full || echo "  [WARN] the rebuild reported a problem (above)."
else echo "  Not rebuilt. Later: bash scripts/runtime/manage-stack.sh full"; fi
