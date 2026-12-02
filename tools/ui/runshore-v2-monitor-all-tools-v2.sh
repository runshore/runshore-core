#!/usr/bin/env bash
# =============================================================================
# runshore-v2-monitor-all-tools-v2.sh
# RUN ON: Mac. Monitor asks every tool a customer database is registered with (PMM, New Relic),
# not only PMM. (v1 stopped because it checked the formatting of files it does not change.)
#   1. Checks the 4 files to change are the expected versions (SHA-256); backs them up.
#   2. Copies in the new versions from tools/ui/payload/monitor-all-tools-v2 (+2 new files).
#   3. gofmt (changed files only), go vet, go test (Monitor + Customer), npm run build.
#      Any failure: every file restored and the 2 new files removed.
#   4. Rebuild + restart RunShore (asks).
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAY="$REPO/tools/ui/payload/monitor-all-tools-v2"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/monitor-all-tools-v2-$TS.log"; mkdir -p "$(dirname "$LOG")"
BACKUP="$REPO/logs/backups/monitor-all-tools-v2-$TS"
exec > >(tee "$LOG") 2>&1
CHANGED=(ui/backend/routes/observe_customer_collectors.go ui/backend/routes/observe_customer_collectors_test.go ui/backend/routes/observe_customer_databases.go ui/frontend/src/components/observe/MonitorPanel.jsx)
NEW=(ui/backend/routes/observe_customer_monitor_all.go ui/backend/routes/observe_customer_monitor_all_test.go)
expect() { case "$1" in
  ui/backend/routes/observe_customer_databases.go) echo 006ad90a27e90d577978f240eaf865fafa0d16f770695a655255c2c6717cac1d;;
  ui/backend/routes/observe_customer_collectors_test.go) echo ffe5645f34f15834647693647b689160d607dcc9027c2cdfbecc31b2ef121003;;
  ui/backend/routes/observe_customer_collectors.go) echo ce09dad5d1e4c11c0738b9bd651375cdde8d1edb5e27e7a75c5488102298b78f;;
  ui/frontend/src/components/observe/MonitorPanel.jsx) echo 07d6974d74ba4ace5c933df897f322302344e1c21721d00caf212d3433433a69;;
  *) echo none;; esac; }
step() { echo; echo "=== $* ==="; }
run()  { echo "+ $*"; "$@"; }
ask()  { local a; read -r -p "$1 (Type y and Enter. Do not paste other commands while this waits.) " a < /dev/tty; [ "$a" = "y" ]; }
sha()  { shasum -a 256 "$1" | cut -c1-64; }
APPLIED=0; OK=0
restore() {
  echo; echo "=== FAILED: restoring the files ==="
  for f in "${CHANGED[@]}"; do cp -p "$BACKUP/$f" "$REPO/$f" && echo "  restored $f"; done
  for f in "${NEW[@]}"; do rm -f "$REPO/$f" && echo "  removed $f"; done
}
finish() { local rc=$?; if [ "$APPLIED" = 1 ] && [ "$OK" != 1 ] && [ "$rc" != 0 ]; then restore; fi
  echo; echo "Log: ${LOG#$REPO/}"; command -v pbcopy >/dev/null && { sleep 0.3; pbcopy < "$LOG"; echo "(Output copied to clipboard.)"; }; }
trap finish EXIT

step "1. Check and back up"
for f in "${CHANGED[@]}"; do
  s="$(sha "$REPO/$f")"
  if [ "$s" = "$(sha "$PAY/$f")" ]; then echo "  $f: already the new version"
  elif [ "$s" = "$(expect "$f")" ]; then echo "  $f: expected version"
  else echo "  $f: changed since this installer was made. Nothing changed."; exit 1; fi
done
for f in "${NEW[@]}" "${CHANGED[@]}"; do [ -f "$PAY/$f" ] || { echo "  payload missing: $f. Nothing changed."; exit 1; }; done
for f in "${CHANGED[@]}"; do mkdir -p "$BACKUP/$(dirname "$f")"; cp -p "$REPO/$f" "$BACKUP/$f"; done
echo "  backup: ${BACKUP#$REPO/}"

step "2. Install"
APPLIED=1
for f in "${CHANGED[@]}" "${NEW[@]}"; do echo "+ cp payload/$f"; cp "$PAY/$f" "$REPO/$f"; done

step "3. Checks"
cd "$REPO/ui/backend"
GOFILES=(); for f in "${CHANGED[@]}" "${NEW[@]}"; do case "$f" in *.go) GOFILES+=("${f#ui/backend/}");; esac; done
echo "+ gofmt -l ${GOFILES[*]}"; BAD="$(gofmt -l "${GOFILES[@]}")"; [ -z "$BAD" ] || { echo "  not formatted: $BAD"; exit 1; }; echo "  formatted"
run go vet ./routes/
run go test -count=1 -run 'MonitorAll|CustomerDB|Collector|ActionSetsConnectionResult' ./routes/
cd "$REPO/ui/frontend"
echo "+ npm run build"; npm run build > /tmp/rs-monitor-build.log 2>&1 || { tail -20 /tmp/rs-monitor-build.log; exit 1; }; tail -2 /tmp/rs-monitor-build.log
OK=1
echo; echo "RESULT: installed and checked."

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
echo "Then: Customer -> Monitor -> Check all databases. Expected: Registered, 1/2 · New Relic (MySQL,"
echo "PostgreSQL, MongoDB) and 1/1 · New Relic (spring-ase)."
