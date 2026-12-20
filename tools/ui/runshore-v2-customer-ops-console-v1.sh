#!/usr/bin/env bash
# =============================================================================
# runshore-v2-customer-ops-console-v1.sh
# RUN ON: Mac. Adds DEMO's Operations Console button to the CUSTOMER workspace: in the
# "Customer databases" header, where DEMO has it (same OpsActions component, same modal).
# Customer gets the Operations Console only; Workloads and Run Diagnostics stay DEMO-only.
#   1. Back up 3 files.  2. Edit (anchors checked).  3. npm run build.  Failure: files restored.
# The UI (Vite :5173) reloads by itself; no backend restart.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/customer-ops-console-v1-$TS.log"; mkdir -p "$(dirname "$LOG")" "$REPO/logs/tmp"
BACKUP="$REPO/logs/backups/customer-ops-console-v1-$TS"
exec > >(tee "$LOG") 2>&1
S=ui/frontend/src
CHANGED=($S/components/DiscoveryPanel.jsx $S/components/observe/ObserveWorkspace.jsx $S/App.jsx)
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
if grep -q 'liveHeaderActions' "$REPO/$S/components/observe/ObserveWorkspace.jsx"; then echo "  already installed. Nothing changed."; OK=1; exit 0; fi
for f in "${CHANGED[@]}"; do mkdir -p "$BACKUP/$(dirname "$f")"; cp -p "$REPO/$f" "$BACKUP/$f"; echo "  backed up $f"; done

echo; echo "=== 2. Edit ==="
APPLIED=1
echo "+ python3: OpsActions consoleOnly; ObserveWorkspace liveHeaderActions; App passes the Operations Console"
python3 - "$REPO/$S" <<'PY'
import sys, pathlib
root = pathlib.Path(sys.argv[1])
def edit(rel, old, new, count=1):
    p = root / rel; s = p.read_text()
    if s.count(old) != count:
        sys.exit(f"  anchor found {s.count(old)}x (expected {count}) in {rel}: {old[:70]!r}")
    p.write_text(s.replace(old, new)); print(f"  edited {rel}")
edit("components/DiscoveryPanel.jsx",
     'export function OpsActions({ domainScope, onOpenOperationsConsole,',
     'export function OpsActions({ consoleOnly = false, domainScope, onOpenOperationsConsole,')
edit("components/DiscoveryPanel.jsx",
     '        { ["kubernetes", "aws", "azure", "gcp"].includes(String(domainScope || "").toLowerCase()) && (',
     '        { !consoleOnly && ["kubernetes", "aws", "azure", "gcp"].includes(String(domainScope || "").toLowerCase()) && ( // runshore-customer-ops-console: Workloads / Diagnostics are DEMO-only',
     count=2)
edit("components/observe/ObserveWorkspace.jsx",
     'demoView, onRegistrationAction, onToolAction, isToolRunning }) {',
     'demoView, onRegistrationAction, onToolAction, isToolRunning, liveHeaderActions = null }) {')
edit("components/observe/ObserveWorkspace.jsx",
     'onToolAction={onToolAction} isToolRunning={isToolRunning} />',
     'onToolAction={onToolAction} isToolRunning={isToolRunning} headerActions={live ? liveHeaderActions : null} />')
edit("App.jsx",
     '        isToolRunning={targetIsDeployed}\n        demoView=',
     '        isToolRunning={targetIsDeployed}\n'
     '        liveHeaderActions={ /* runshore-customer-ops-console: CUSTOMER gets the Operations Console, as DEMO */\n'
     '          <OpsActions consoleOnly domainScope={domainScope} onOpenOperationsConsole={() => setOperationsConsoleOpen(true)} height="26px" />\n'
     '        }\n'
     '        demoView=')
PY

echo; echo "=== 3. Checks ==="
cd "$REPO/ui/frontend"
echo "+ npm run build"
npm run build > "$REPO/logs/tmp/customer-ops-console-build-$TS.txt" 2>&1 || { tail -20 "$REPO/logs/tmp/customer-ops-console-build-$TS.txt"; exit 1; }
tail -2 "$REPO/logs/tmp/customer-ops-console-build-$TS.txt"
OK=1
echo; echo "RESULT: installed and checked."
echo "Next: reload the page -> Customer -> Databases: Operations Console is in the Customer databases header."
