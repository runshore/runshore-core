#!/usr/bin/env bash
# =============================================================================
# runshore-v2-monitor-all-tools-v1.sh
# RUN ON: Mac. Monitor asks every tool a customer database is registered with (PMM, New Relic),
# not only PMM. The files are already in place; this checks them and restores the backup on failure:
#   gofmt, go vet, go test (Monitor + Customer), npm run build. Then rebuild + restart (asks).
# Changed: ui/backend/routes/observe_customer_collectors.go, observe_customer_databases.go,
#   observe_customer_collectors_test.go, ui/frontend/src/components/observe/MonitorPanel.jsx
# New: ui/backend/routes/observe_customer_monitor_all.go (+ _test.go)
# Backup: logs/backups/monitor-all-tools-20261129-163935
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BACKUP="$REPO/logs/backups/monitor-all-tools-20261129-163935"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/monitor-all-tools-v1-$TS.log"; mkdir -p "$(dirname "$LOG")"
exec > >(tee "$LOG") 2>&1
CHANGED=(ui/backend/routes/observe_customer_collectors.go ui/backend/routes/observe_customer_collectors_test.go ui/backend/routes/observe_customer_databases.go ui/frontend/src/components/observe/MonitorPanel.jsx)
NEW=(ui/backend/routes/observe_customer_monitor_all.go ui/backend/routes/observe_customer_monitor_all_test.go)
step() { echo; echo "=== $* ==="; }
run()  { echo "+ $*"; "$@"; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
OK=0
restore() {
  echo; echo "=== FAILED: restoring the files from the backup ==="
  for f in "${CHANGED[@]}"; do cp -p "$BACKUP/$f" "$REPO/$f" && echo "  restored $f"; done
  for f in "${NEW[@]}"; do mkdir -p "$REPO/logs/backups/monitor-all-tools-failed-$TS"; mv "$REPO/$f" "$REPO/logs/backups/monitor-all-tools-failed-$TS/" 2>/dev/null && echo "  moved aside $f"; done
}
finish() { local rc=$?; [ "$OK" = 1 ] || [ "$rc" = 0 ] || restore; echo; echo "Log: ${LOG#$REPO/}"; command -v pbcopy >/dev/null && { sleep 0.3; pbcopy < "$LOG"; echo "(Output copied to clipboard.)"; }; }
trap finish EXIT

step "1. Files and backup"
for f in "${CHANGED[@]}"; do [ -f "$BACKUP/$f" ] || { echo "  backup missing: $f"; OK=1; exit 1; }; done
for f in "${NEW[@]}" "${CHANGED[@]}"; do [ -f "$REPO/$f" ] || { echo "  missing: $f"; exit 1; }; echo "  $f"; done

step "2. Backend checks"
cd "$REPO/ui/backend"
echo "+ gofmt -l routes/"; BAD="$(gofmt -l routes/)"; [ -z "$BAD" ] || { echo "  not gofmt-formatted: $BAD"; exit 1; }; echo "  formatted"
run go vet ./routes/
run go test -count=1 -run 'MonitorAll|CustomerDB|Collector|ActionSetsConnectionResult' ./routes/

step "3. Frontend build"
cd "$REPO/ui/frontend"
echo "+ npm run build"; npm run build > /tmp/rs-monitor-build.log 2>&1 || { tail -20 /tmp/rs-monitor-build.log; exit 1; }; tail -3 /tmp/rs-monitor-build.log
OK=1
echo; echo "RESULT: checks passed."

step "4. Rebuild and restart RunShore (the backend is a compiled program)"
if limactl list 2>/dev/null | grep -q 'runshore-linux.*Running'; then
  echo "  The Lima VM runshore-linux is running, so manage-stack refuses. Run: limactl stop runshore-linux"
  echo "  then: bash scripts/runtime/manage-stack.sh full"
elif ask "Rebuild and restart RunShore now (bash scripts/runtime/manage-stack.sh full; RunShore's own processes only)?"; then
  cd "$REPO"; echo "+ bash scripts/runtime/manage-stack.sh full"
  bash scripts/runtime/manage-stack.sh full || echo "  [WARN] the rebuild reported a problem (above)."
else
  echo "  Not rebuilt. The change runs after: bash scripts/runtime/manage-stack.sh full"
fi
echo
echo "Then: Customer -> Monitor -> Check all databases. Expected: Registered, 1/2 · New Relic (MySQL, PostgreSQL,"
echo "MongoDB: PMM cleared) and 1/1 · New Relic (spring-ase: PMM does not support ASE)."
