#!/usr/bin/env python3
"""cdb-ui-fixes-v1 (12 Dec 2026), Customer and Inhouse databases table (CustomerDatabasesPanel.jsx):
  1. The Actions menu fits its column: it grew to its longest option ("Change password...") and spilled over
     the Observability buttons (S). Now width 100%, at most 116 px; both Actions menus.
  2. Change password: no silent cut at 200 characters (a pasted log became a 200-character password).
     Longer than 200 or with line breaks is refused with a hint; the field shows the length typed
     (48 for the customer site's password), never the value.
Usage: python3 edits.py <repo-root>. Needs cdb-password-v1 applied first."""
import sys
from pathlib import Path
root = Path(sys.argv[1]); out = []
F = "ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx"
p = root / F; t = p.read_text()
if "runshore-cdb-password-v1" not in t:
    print(f"  FAIL  {F}: Change password (cdb-password-v1) is not applied; run that first"); sys.exit(1)

def edit(label, old, new, count=1):
    global t
    if new in t:
        out.append(f"  SKIP  {label} already applied"); return
    n = t.count(old)
    if n != count:
        print(f"  FAIL  {label}: anchor found {n} times (expected {count})"); sys.exit(1)
    t = t.replace(old, new); out.append(f"  OK    {label}")

edit("Actions menus fit their column (x2)",
     'style={{ ...(busyOn(db.name) ? btnWorking : btn), height: "28px", padding: "0 8px" }}',
     'style={{ ...(busyOn(db.name) ? btnWorking : btn), height: "28px", padding: "0 8px", width: "100%", maxWidth: "116px", minWidth: 0, boxSizing: "border-box" }}',
     count=2)
edit("no silent cut at 200",
     ' value={pwValue} maxLength={200} onChange=',
     ' value={pwValue} onChange=')
edit("refuse over 200 or line breaks",
     '    if (!pwValue) { setPwError("Enter the new password. RunShore keeps the current one until you do."); return; }\n',
     '    if (!pwValue) { setPwError("Enter the new password. RunShore keeps the current one until you do."); return; }\n'
     '    // runshore-cdb-ui-fixes-v1: a pasted log used to be cut silently to 200 characters and stored\n'
     '    if (pwValue.length > 200 || /[\\r\\n]/.test(pwValue)) { setPwError(`That is ${pwValue.length} characters: longer than 200 or more than one line. Did you paste something else (a log)? Copy the password again.`); return; }\n')
edit("show the length typed",
     '''onChange={(event) => { setPwValue(event.target.value); setPwError(""); }} style={{ boxSizing: "border-box", width: "100%", padding: "9px 10px", border: "1px solid #465160", borderRadius: "4px", background: "#151A22", color: "#E3E7EC" }} />
                            </label>
''',
     '''onChange={(event) => { setPwValue(event.target.value); setPwError(""); }} style={{ boxSizing: "border-box", width: "100%", padding: "9px 10px", border: "1px solid #465160", borderRadius: "4px", background: "#151A22", color: "#E3E7EC" }} />
                            </label>
                            {pwValue && <span style={{ color: pwValue.length > 200 ? "#F28B82" : "#A4AAB3", fontSize: "11px" }}>{pwValue.length} characters (the value is never shown)</span>}
''')
p.write_text(t)
print("\n".join(out))
