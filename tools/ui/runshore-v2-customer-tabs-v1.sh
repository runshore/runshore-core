#!/usr/bin/env bash
# =============================================================================
# runshore-v2-customer-tabs-v1.sh
# RUN ON: Mac. CUSTOMER workspace gets DEMO's tab panel under the Customer databases table, with the
# Containers and Ask AI tabs (same DiscoveryPanel component and data as DEMO; other tabs stay DEMO-only).
#   DiscoveryPanel: optional `tabs` prop (default: all tabs, so DEMO is unchanged); a tab not in the list
#                   falls back to the first one.
#   ObserveWorkspace: optional `liveBelow` element, shown under the shared panel in CUSTOMER.
#   App: passes the panel (tabs Containers, Ask AI; actions row hidden: the Operations Console is in
#        the Customer databases header, as in DEMO).
# 1. Back up 3 files.  2. Edit (anchors checked).  3. npm run build.  Failure: files restored.
# The UI (Vite :5173) reloads by itself; no backend restart.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/customer-tabs-v1-$TS.log"; mkdir -p "$(dirname "$LOG")" "$REPO/logs/tmp"
BACKUP="$REPO/logs/backups/customer-tabs-v1-$TS"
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
if grep -q 'liveBelow' "$REPO/$S/components/observe/ObserveWorkspace.jsx"; then echo "  already installed. Nothing changed."; OK=1; exit 0; fi
grep -q 'liveHeaderActions' "$REPO/$S/App.jsx" || { echo "  run tools/ui/runshore-v2-customer-ops-console-v1.sh first"; OK=1; exit 1; }
for f in "${CHANGED[@]}"; do mkdir -p "$BACKUP/$(dirname "$f")"; cp -p "$REPO/$f" "$BACKUP/$f"; echo "  backed up $f"; done

echo; echo "=== 2. Edit ==="
APPLIED=1
echo "+ python3: DiscoveryPanel tabs prop; ObserveWorkspace liveBelow; App passes Containers + Ask AI"
python3 - "$REPO/$S" <<'PY'
import sys, pathlib, re
root = pathlib.Path(sys.argv[1])
def edit(rel, old, new, count=1):
    p = root / rel; s = p.read_text()
    if s.count(old) != count:
        sys.exit(f"  anchor found {s.count(old)}x (expected {count}) in {rel}: {old[:70]!r}")
    p.write_text(s.replace(old, new)); print(f"  edited {rel}")
D = "components/DiscoveryPanel.jsx"
edit(D, "export default function DiscoveryPanel({\n  styles,\n  activeTab,\n",
        "export default function DiscoveryPanel({\n  styles,\n  activeTab: activeTabProp,\n")
p = root / D; s = p.read_text()
m = re.search(r"\n(\s*)hideActions = false,([^\n]*)\n\}\) \{\n", s)
if not m: sys.exit("  hideActions anchor not found in DiscoveryPanel.jsx")
ind = m.group(1)
s = s[:m.start()] + f"\n{ind}hideActions = false,{m.group(2)}\n{ind}tabs = TABS, // runshore-customer-tabs: CUSTOMER shows a subset\n}}) {{\n" \
    "  const activeTab = tabs.includes(activeTabProp) ? activeTabProp : tabs[0]; // runshore-customer-tabs\n" + s[m.end():]
p.write_text(s); print(f"  edited {D}")
edit(D, "{TABS.map((tab) => (", "{tabs.map((tab) => (")
W = "components/observe/ObserveWorkspace.jsx"
edit(W, "isToolRunning, liveHeaderActions = null }) {", "isToolRunning, liveHeaderActions = null, liveBelow = null }) {")
edit(W, "{embeds ? null : shared}\n            {demoExtra}",
        "{embeds ? null : shared}\n            {demoExtra}\n            {live ? liveBelow : null /* runshore-customer-tabs */}")
A = "App.jsx"
edit(A, '          <OpsActions consoleOnly domainScope={domainScope} onOpenOperationsConsole={() => setOperationsConsoleOpen(true)} height="26px" />\n        }\n',
        '          <OpsActions consoleOnly domainScope={domainScope} onOpenOperationsConsole={() => setOperationsConsoleOpen(true)} height="26px" />\n        }\n'
        '        liveBelow={ /* runshore-customer-tabs: DEMO\'s tab panel with Containers and Ask AI */\n'
        '          <DiscoveryPanel tabs={["CONTAINERS", "ASK AI"]} hideActions styles={DEMO_PANEL_STYLES}\n'
        '            activeTab={activeTab} setActiveTab={setActiveTab} refreshTrigger={refreshTrigger}\n'
        '            copyFeedback={copyFeedback} copyLogToClipboard={copyLogToClipboard}\n'
        '            activeLogContext={activeLogContext} setActiveLogContext={setActiveLogContext}\n'
        '            logHistory={logHistory} selectedRunKey={selectedRunKey} selectActivityRun={selectActivityRun}\n'
        '            domainScope={domainScope} cloudInventoryProgress={cloudInventoryProgress} containerList={containerList}\n'
        '            scoreboard={scoreboard} scoreboardScopes={scoreboardScopes} scoreboardLoading={scoreboardLoading}\n'
        '            scoreboardError={scoreboardError} resetScoreboard={resetScoreboard} refreshScoreboard={refreshScoreboard}\n'
        '            selectedDB={selectedDB} pipelineStatus={pipelineStatus}\n'
        '            onOpenOperationsConsole={() => setOperationsConsoleOpen(true)} onRunDiagnostics={handleRunDiagnostics}\n'
        '            diagnosticsRunning={diagnosticsRunning} />\n'
        '        }\n')
PY

echo; echo "=== 3. Checks ==="
cd "$REPO/ui/frontend"
echo "+ npm run build"
npm run build > "$REPO/logs/tmp/customer-tabs-build-$TS.txt" 2>&1 || { tail -20 "$REPO/logs/tmp/customer-tabs-build-$TS.txt"; exit 1; }
tail -2 "$REPO/logs/tmp/customer-tabs-build-$TS.txt"
OK=1
echo; echo "RESULT: installed and checked."
echo "Next: reload -> Customer -> Databases: Containers and Ask AI tabs under the table."
