#!/usr/bin/env bash
# =============================================================================
# runshore-v2-customer-feed-v1.sh
# RUN ON: Mac. CUSTOMER Databases works like DEMO: results go into the feed, not into an extra box.
#   - The tab panel under the table gets an Activity tab first (Activity, Containers, Ask AI).
#   - Test connection / Edit-Save / Remove results are written to that Activity feed (with Copy Log,
#     like DEMO); the separate result box under the table is no longer shown in CUSTOMER.
#   - The page ends level with the menu again (customer-tabs-depth-v1 undone): no page scrolling;
#     the column scrolls inside itself, as every other page.
# 1. Back up 3 files. 2. Edit (anchors checked). 3. npm run build. Failure: files restored.
# The UI (Vite :5173) reloads by itself.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/customer-feed-v1-$TS.log"; mkdir -p "$(dirname "$LOG")" "$REPO/logs/tmp"
BACKUP="$REPO/logs/backups/customer-feed-v1-$TS"
exec > >(tee "$LOG") 2>&1
S=ui/frontend/src
CHANGED=($S/components/observe/CustomerDatabasesPanel.jsx $S/components/observe/ObserveWorkspace.jsx $S/App.jsx)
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
if grep -q 'runshore-customer-feed' "$REPO/${CHANGED[0]}"; then echo "  already installed. Nothing changed."; OK=1; exit 0; fi
for f in "${CHANGED[@]}"; do mkdir -p "$BACKUP/$(dirname "$f")"; cp -p "$REPO/$f" "$BACKUP/$f"; echo "  backed up $f"; done

echo; echo "=== 2. Edit ==="
APPLIED=1
echo "+ python3: results -> Activity feed; Activity tab; page depth restored"
python3 - "$REPO/$S" <<'PY'
import sys, pathlib
root = pathlib.Path(sys.argv[1])
def edit(rel, old, new, count=1):
    p = root / rel; s = p.read_text()
    if s.count(old) != count:
        sys.exit(f"  anchor found {s.count(old)}x (expected {count}) in {rel}: {old[:70]!r}")
    p.write_text(s.replace(old, new)); print(f"  edited {rel}")
C = "components/observe/CustomerDatabasesPanel.jsx"
edit(C, "headerActions = null, below = null }) {", "headerActions = null, below = null, onResult = null }) {")
edit(C, '''    setBusy(label);
    setResult(null);
    try {
      const data = await action();
      setResult({ ok: true, title: label, lines: data.checks || data.lines || [], message: data.message || "" });
      await load();
    } catch (error) {
      setResult({ ok: false, title: label, lines: error.checks || [], message: error.message });
    } finally {''',
'''    setBusy(label);
    setResult(null);
    // runshore-customer-feed: with onResult (CUSTOMER) the result goes to the Activity feed, as in DEMO
    const report = (r) => { setResult(r); if (onResult) onResult(r); };
    if (onResult) onResult({ running: true, title: label, lines: [], message: "" });
    try {
      const data = await action();
      report({ ok: true, title: label, lines: data.checks || data.lines || [], message: data.message || "" });
      await load();
    } catch (error) {
      report({ ok: false, title: label, lines: error.checks || [], message: error.message });
    } finally {''')
edit(C, "      {result && (\n        <section style={{ ...panel, padding: \"10px 12px\"",
        "      {result && !onResult && (\n        <section style={{ ...panel, padding: \"10px 12px\"")
W = "components/observe/ObserveWorkspace.jsx"
edit(W, "liveHeaderActions = null, liveBelow = null }) {", "liveHeaderActions = null, liveBelow = null, liveOnResult = null }) {")
edit(W, "below={live ? liveBelow : null} />", "below={live ? liveBelow : null} onResult={live ? liveOnResult : null} />")
edit(W, '  const grows = live && current === "connect" && Boolean(liveBelow); // runshore-customer-tabs-depth: Databases + tab panel grows below the menu\n',
        '  const grows = false; // runshore-customer-feed: page ends level with the menu again (results go to the feed)\n')
A = "App.jsx"
edit(A, '<DiscoveryPanel tabs={["CONTAINERS", "ASK AI"]} hideActions',
        '<DiscoveryPanel tabs={["ACTIVITY", "CONTAINERS", "ASK AI"]} hideActions')
edit(A, "        liveBelow={ /* runshore-customer-tabs:",
        '''        liveOnResult={(r) => { /* runshore-customer-feed: CUSTOMER results in the Activity feed (Copy Log), as DEMO */
          const lines = (r.lines || []).map((l) => `${l.status}  ${l.text}`);
          if (r.message) lines.push(r.message);
          setActiveLogContext({
            type: "DATABASE", name: r.title, action: "CUSTOMER",
            logStream: `${r.title}${r.running ? "\\nRunning..." : ""}\\n\\n${lines.join("\\n")}`,
            status: r.running ? "RUNNING" : r.ok ? "SUCCESS" : "ERROR",
          });
          setActiveTab("ACTIVITY");
        }}
        liveBelow={ /* runshore-customer-tabs:''')
PY

echo; echo "=== 3. Checks ==="
cd "$REPO/ui/frontend"
echo "+ npm run build"
npm run build > "$REPO/logs/tmp/customer-feed-build-$TS.txt" 2>&1 || { tail -20 "$REPO/logs/tmp/customer-feed-build-$TS.txt"; exit 1; }
tail -2 "$REPO/logs/tmp/customer-feed-build-$TS.txt"
OK=1
echo; echo "RESULT: installed and checked."
echo "Next: reload -> Customer -> Databases -> Actions -> Test connection: the result shows in the Activity tab (Copy Log)."
