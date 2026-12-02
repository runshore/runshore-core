#!/usr/bin/env bash
# =============================================================================
# runshore-v2-cdb-actions-menu-v1.sh
# RUN ON: Mac. Customer databases table: Test connection / Edit / Remove become one "Actions"
# dropdown, so each row is one line (lower rows, shorter panel). Same actions, same rules:
# Edit and Remove are offered only while the database is not registered with any tool.
#   1. Back up CustomerDatabasesPanel.jsx.  2. Edit (anchors checked).  3. npm run build.  Failure: restored.
# The UI (Vite :5173) reloads by itself.
# =============================================================================
set -Eeuo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"; LOG="$REPO/logs/ui-changes/cdb-actions-menu-v1-$TS.log"; mkdir -p "$(dirname "$LOG")" "$REPO/logs/tmp"
BACKUP="$REPO/logs/backups/cdb-actions-menu-v1-$TS"
exec > >(tee "$LOG") 2>&1
F=ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx
OK=0; APPLIED=0
on_exit() {
  if [ "$APPLIED" = 1 ] && [ "$OK" = 0 ]; then echo; echo "=== FAILED: restoring ==="; cp -p "$BACKUP/$F" "$REPO/$F" && echo "  restored $F"; fi
  echo; echo "Log: ${LOG#$REPO/}"
  sleep 1; command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(Output copied to clipboard.)"
}
trap on_exit EXIT

echo "=== 1. Back up ==="
if grep -q 'runshore-cdb-actions-menu' "$REPO/$F"; then echo "  already installed. Nothing changed."; OK=1; exit 0; fi
mkdir -p "$BACKUP/$(dirname "$F")"; cp -p "$REPO/$F" "$BACKUP/$F"; echo "  backed up $F"

echo; echo "=== 2. Edit ==="
APPLIED=1
echo "+ python3: three action buttons -> one Actions dropdown"
python3 - "$REPO/$F" <<'PY'
import sys, re
p = sys.argv[1]; s = open(p).read()
start = '<div style={{ display: "flex", gap: "6px", flexWrap: "wrap", justifyContent: "center" }}>\n'
m = re.search(re.escape(start) + r'(\s*)<button type="button" title="Test the connection and the monitoring account \(read only\)".*?\n\s*</div>\n', s, re.S)
if not m or s.count('title="Test the connection and the monitoring account (read only)"') != 1:
    sys.exit("  actions block not found exactly once")
ind = m.group(1)
new = (start.replace('gap: "6px", flexWrap: "wrap", ', '') +
f'''{ind}{{/* runshore-cdb-actions-menu: one dropdown instead of three buttons, so each row is one line */}}
{ind}<select aria-label={{`Actions for ${{db.name}}`}} title="Test connection, Edit, Remove" value=""
{ind}  style={{{{ ...(busyOn(db.name) ? btnWorking : btn), height: "28px", padding: "0 8px" }}}} disabled={{Boolean(busy) || regBusy}}
{ind}  onChange={{(e) => {{
{ind}    const a = e.target.value;
{ind}    if (a === "test") run(`Test ${{db.name}}`, () => testCustomerDatabase(db.name));
{ind}    else if (a === "edit") startEdit(db);
{ind}    else if (a === "remove") run(`Remove ${{db.name}}`, async () => {{ const r = await removeCustomerDatabase(db.name); if (editing === db.name) cancelEdit(); return r; }});
{ind}  }}}}>
{ind}  <option value="" disabled>{{busyOn(db.name) ? WORKING[busyOn(db.name)] : "Actions"}}</option>
{ind}  <option value="test">Test connection</option>
{ind}  {{!db.registered && !Object.values(db.tools || {{}}).some(Boolean) && <option value="edit">Edit</option>}}
{ind}  {{!db.registered && !Object.values(db.tools || {{}}).some(Boolean) && <option value="remove">Remove</option>}}
{ind}</select>
''' + ind[:-2] + '</div>\n')
s = s[:m.start()] + new + s[m.end():]
open(p, "w").write(s); print("  edited", p.split("runshore-v2/")[-1])
PY

echo; echo "=== 3. Checks ==="
cd "$REPO/ui/frontend"
echo "+ npm run build"
npm run build > "$REPO/logs/tmp/cdb-actions-menu-build-$TS.txt" 2>&1 || { tail -20 "$REPO/logs/tmp/cdb-actions-menu-build-$TS.txt"; exit 1; }
tail -2 "$REPO/logs/tmp/cdb-actions-menu-build-$TS.txt"
OK=1
echo; echo "RESULT: installed and checked."
echo "Next: reload -> Customer -> Databases: one Actions dropdown per row."
