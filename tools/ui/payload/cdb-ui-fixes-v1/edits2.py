#!/usr/bin/env python3
"""cdb-actions-dots (12 Dec 2026, after cdb-ui-fixes-v1): the row menu shows "⋯" instead of a second "Actions"
with a down arrow (the column is already headed Actions). No arrow; while an action runs it widens to name it
("Testing..."). Both row menus (customer records and Inhouse copies). Usage: python3 edits2.py <repo-root>."""
import sys
from pathlib import Path
root = Path(sys.argv[1]); out = []
F = "ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx"
p = root / F; t = p.read_text()
T = "runshore-cdb-actions-dots"
HELPER = f'''// {T}: the row menu is a "⋯" button (the column is already headed Actions), no arrow; while an action
// runs it widens to name it ("Testing...").
const actionsMenu = (working) => (working
  ? {{ ...btnWorking, height: "28px", padding: "0 10px", appearance: "none", WebkitAppearance: "none", textAlignLast: "center" }}
  : {{ ...btn, height: "28px", width: "34px", padding: 0, boxSizing: "border-box", appearance: "none", WebkitAppearance: "none", fontSize: "15px", lineHeight: 1, textAlign: "center", textAlignLast: "center" }});
'''
ANCH = 'const label = { display: "flex", flexDirection: "column", gap: "5px", fontSize: "11px", color: "#A4AAB3" };\n'
if HELPER in t: out.append("  SKIP  helper already applied")
elif t.count(ANCH) != 1: print("  FAIL  helper anchor not found once"); sys.exit(1)
else: t = t.replace(ANCH, HELPER + ANCH); out.append("  OK    helper actionsMenu")
NEWSTYLE = 'style={actionsMenu(Boolean(busyOn(db.name)))}'
olds = ['style={{ ...(busyOn(db.name) ? btnWorking : btn), height: "28px", padding: "0 8px", width: "100%", maxWidth: "116px", minWidth: 0, boxSizing: "border-box" }}',
        'style={{ ...(busyOn(db.name) ? btnWorking : btn), height: "28px", padding: "0 8px" }}']
n = sum(t.count(o) for o in olds)
if t.count(NEWSTYLE) == 2 and n == 0: out.append("  SKIP  menu style already applied")
elif n == 2:
    for o in olds: t = t.replace(o, NEWSTYLE)
    out.append("  OK    both row menus use actionsMenu")
else: print(f"  FAIL  row menu style found {n} times (expected 2)"); sys.exit(1)
OLDOPT = '<option value="" disabled>{busyOn(db.name) ? WORKING[busyOn(db.name)] : "Actions"}</option>'
NEWOPT = '<option value="" disabled>{busyOn(db.name) ? WORKING[busyOn(db.name)] : "⋯"}</option>'
if t.count(NEWOPT) == 2 and t.count(OLDOPT) == 0: out.append("  SKIP  label already applied")
elif t.count(OLDOPT) == 2: t = t.replace(OLDOPT, NEWOPT); out.append('  OK    both row menus read "⋯"')
else: print(f"  FAIL  menu label found {t.count(OLDOPT)} times (expected 2)"); sys.exit(1)
p.write_text(t); print("\n".join(out))
