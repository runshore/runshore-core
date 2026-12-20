#!/usr/bin/env python3
"""cdb-register-in-menu (12 Dec 2026, after cdb-actions-dots): Register... joins the row menu, under Test
connection, and opens the Registration panel; the blue > after P N S goes for rows that have the menu (customer
records, Inhouse copies). DEMO rows have no row menu, so they keep the > (and the chips stay clickable everywhere).
Usage: python3 edits3.py <repo-root>."""
import sys
from pathlib import Path
root = Path(sys.argv[1]); out = []
T = "runshore-cdb-register-in-menu"
F = "ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx"
O = "ui/frontend/src/components/shared/ObsRegistration.jsx"
texts = {F: (root / F).read_text(), O: (root / O).read_text()}
if "runshore-cdb-password-v1" not in texts[F]:
    print("  FAIL  Change password (cdb-password-v1) is not applied; run that first"); sys.exit(1)

def edit(rel, label, old, new):
    t = texts[rel]
    if new in t: out.append(f"  SKIP  {rel.split('/')[-1]}: {label} already applied"); return
    n = t.count(old)
    if n != 1: print(f"  FAIL  {rel}: {label}: anchor found {n} times"); sys.exit(1)
    texts[rel] = t.replace(old, new, 1); out.append(f"  OK    {rel.split('/')[-1]}: {label}")

edit(O, "chevron prop", "export function RegistrationCell({ db, states, isCustomer, onOpen, disabled, toolRunning }) {",
     "export function RegistrationCell({ db, states, isCustomer, onOpen, disabled, toolRunning, chevron = true }) {")
edit(O, "chevron optional", '      <span aria-hidden="true" style={{ color: "#79B8FF", fontSize: "12px" }}>›</span>\n',
     f'      {{chevron && <span aria-hidden="true" style={{{{ color: "#79B8FF", fontSize: "12px" }}}}>›</span>}}{{/* {T}: rows with a menu open it from Register... */}}\n')
edit(F, "openRegistration", "  const closePasswordChange = () =>",
     f"  // {T}: the Registration panel for one database (row menu Register..., or the P N S chips)\n"
     "  const openRegistration = (db) => { setDrawer([db.name]); setDrawerCollapsed(false); setAdminCollapsed(true); };\n"
     "  const closePasswordChange = () =>")
edit(F, "chips use it; > only on DEMO rows",
     "onOpen={() => { setDrawer([db.name]); setDrawerCollapsed(false); setAdminCollapsed(true); }} />",
     "onOpen={() => openRegistration(db)} chevron={isDemoRow(db)} />")
edit(F, "copy menu handler",
     '                          if (a === "test") run(`Test ${db.name}`, () => testCustomerDatabase(db.name));\n                          else if (a === "stop")',
     '                          if (a === "test") run(`Test ${db.name}`, () => testCustomerDatabase(db.name));\n                          else if (a === "register") openRegistration(db);\n                          else if (a === "stop")')
edit(F, "copy menu option",
     '{!db.pending && db.copy === "running" && <option value="test">Test connection</option>}\n',
     '{!db.pending && db.copy === "running" && <option value="test">Test connection</option>}\n                        {!db.pending && <option value="register">Register…</option>}\n')
edit(F, "record menu handler", '                          else if (a === "edit") startEdit(db);\n',
     '                          else if (a === "register") openRegistration(db);\n                          else if (a === "edit") startEdit(db);\n')
edit(F, "record menu option",
     '<option value="test">Test connection</option>\n                        {db.direction === "pull" && <option value="password">Change password…</option>}\n',
     '<option value="test">Test connection</option>\n                        <option value="register">Register…</option>\n                        {db.direction === "pull" && <option value="password">Change password…</option>}\n')
for rel, t in texts.items(): (root / rel).write_text(t)
print("\n".join(out))
