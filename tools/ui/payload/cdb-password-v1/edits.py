#!/usr/bin/env python3
"""cdb-password-v1 (12 Dec 2026): Change password for customer and Inhouse databases (all engines).
The customer's account is the source of truth; the operator types the new password; RunShore stores it in
RunShore only. Empty passwords are refused, Test runs straight after, registered tools are registered again
(after a passing Test, if ticked), databases on the same server and account can take the same password,
and saving Add or Edit also runs Test. A refused login now says how to fix it.
Usage: python3 edits.py <repo-root> <payload-dir>. Each edit: skipped if already applied, applied only if its
anchor occurs exactly once, else FAIL (the runner restores every file)."""
import shutil, sys
from pathlib import Path
root = Path(sys.argv[1]); payload = Path(sys.argv[2]); out = []
T = "runshore-cdb-password-v1"

def edit(rel, label, old, new):
    p = root / rel; t = p.read_text()
    if new in t:
        out.append(f"  SKIP  {rel}: {label} already applied"); return
    n = t.count(old)
    if n != 1:
        print(f"  FAIL  {rel}: {label}: anchor found {n} times:\n{old}"); sys.exit(1)
    p.write_text(t.replace(old, new, 1)); out.append(f"  OK    {rel}: {label}")

for rel in ["ui/backend/routes/observe_customer_databases_password.go",
            "ui/backend/routes/observe_customer_databases_password_test.go"]:
    src = (payload / rel).read_text(); dst = root / rel
    if dst.exists() and dst.read_text() == src: out.append(f"  SKIP  {rel}: already present")
    elif dst.exists(): print(f"  FAIL  {rel} exists with other content; not overwritten"); sys.exit(1)
    else: shutil.copyfile(payload / rel, dst); out.append(f"  OK    {rel}: new")

# ---- backend route ----
edit("ui/backend/routes/observe_customer_databases.go", "route",
     '\tg.PUT("/:name", editCustomerDatabaseHandler)\n',
     f'\tg.PUT("/:name", editCustomerDatabaseHandler)\n\tg.PUT("/:name/password", changeCustomerDatabasePasswordHandler) // {T}\n')

# ---- API ----
O = "ui/frontend/src/components/observe/observeApi.js"
edit(O, "changeCustomerDatabasePassword",
     'export const editCustomerDatabase = (name, changes) => call(`/${encodeURIComponent(name)}`, { method: "PUT", body: JSON.stringify(changes) });\n',
     'export const editCustomerDatabase = (name, changes) => call(`/${encodeURIComponent(name)}`, { method: "PUT", body: JSON.stringify(changes) });\n'
     f'// {T}: store a new monitoring password in RunShore (the customer\'s account is the source of truth)\n'
     'export const changeCustomerDatabasePassword = (name, password) => call(`/${encodeURIComponent(name)}/password`, { method: "PUT", body: JSON.stringify({ password }) });\n')

# ---- panel ----
F = "ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx"
edit(F, "import", "  editCustomerDatabase,\n  listCustomerDatabases,\n",
     "  editCustomerDatabase,\n  changeCustomerDatabasePassword,\n  listCustomerDatabases,\n")
edit(F, "busy label", 'Start: "Starting...", Drop: "Dropping..." };',
     'Start: "Starting...", Drop: "Dropping...", Password: "Changing password..." };')
edit(F, "state", "  const [confirmRemove, setConfirmRemove] = useState(null);\n",
     "  const [confirmRemove, setConfirmRemove] = useState(null);\n"
     f"  // {T}: Change password (the customer's account is the source of truth; RunShore keeps a copy)\n"
     "  const [pwTarget, setPwTarget] = useState(null);\n"
     '  const [pwValue, setPwValue] = useState("");\n'
     '  const [pwError, setPwError] = useState("");\n'
     "  const [pwAlso, setPwAlso] = useState([]);\n"
     "  const [pwRetool, setPwRetool] = useState(true);\n")
edit(F, "helpers", "  const drawerDbs = (drawer || []).map(",
f'''  // {T}: databases that log in to the same server with the same account (so the same password)
  const sameAccount = (db) => rows.filter((r) => r.name !== db.name && !isDemoRow(r) && !r.deployed && !r.importId && !r.copy
    && r.direction === "pull" && db.direction === "pull" && r.engine === db.engine && r.location === db.location
    && String(r.host || "").toLowerCase() === String(db.host || "").toLowerCase() && Number(r.port) === Number(db.port) && r.user === db.user);
  const toolLabels = {{ pmm: "PMM", newrelic: "New Relic", splunk: "Splunk" }};
  const registeredTools = (db) => [...(db.registered ? ["pmm"] : []), ...["newrelic", "splunk"].filter((t) => db.tools?.[t])];
  const openPasswordChange = (db) => {{
    setPwTarget(db); setPwValue(""); setPwError(""); setPwRetool(true);
    setPwAlso(sameAccount(db).map((r) => r.name));
  }};
  const closePasswordChange = () => {{ setPwTarget(null); setPwValue(""); setPwError(""); }};
  const submitPasswordChange = (event) => {{
    event.preventDefault();
    const target = pwTarget;
    if (!target) return;
    if (!pwValue) {{ setPwError("Enter the new password. RunShore keeps the current one until you do."); return; }}
    const value = pwValue;
    const names = [target.name, ...pwAlso];
    const retool = pwRetool;
    closePasswordChange();
    run(`Password ${{target.name}}`, async () => {{
      const lines = [];
      let failed = 0;
      for (const n of names) {{
        await changeCustomerDatabasePassword(n, value);
        lines.push({{ status: "PASS", text: `${{n}}: new password stored in RunShore only (the customer's own systems are not changed)` }});
        let tested = false;
        try {{
          const t = await testCustomerDatabase(n);
          lines.push(...(t.checks || []));
          tested = true;
        }} catch (error) {{
          failed += 1;
          lines.push(...(error?.checks || []));
          lines.push({{ status: "FAIL", text: `${{n}}: Test with the new password did not pass (${{error instanceof Error ? error.message : String(error)}})` }});
        }}
        const row = rows.find((r) => r.name === n);
        const tools = row ? registeredTools(row) : [];
        if (!tools.length) continue;
        const names2 = tools.map((t) => toolLabels[t]).join(", ");
        if (!tested) {{ lines.push({{ status: "WARN", text: `${{n}}: ${{names2}} not updated because Test did not pass; they keep the old password.` }}); continue; }}
        if (!retool) {{ lines.push({{ status: "WARN", text: `${{n}}: ${{names2}} still use the old password. Register again from the Observability column to update them.` }}); continue; }}
        for (const t of tools) {{
          try {{
            await unregisterCustomerDatabase(n, t);
            await registerCustomerDatabase(n, t);
            lines.push({{ status: "PASS", text: `${{n}}: ${{toolLabels[t]}} registered again with the new password` }});
          }} catch (error) {{
            failed += 1;
            lines.push(...(error?.checks || []));
            lines.push({{ status: "FAIL", text: `${{n}}: ${{toolLabels[t]}} could not be registered again (${{error instanceof Error ? error.message : String(error)}}). Register it from the Observability column.` }});
          }}
        }}
      }}
      if (failed) {{
        const err = new Error(`Password changed in RunShore for ${{names.join(", ")}}; ${{failed}} step(s) did not pass. See below.`);
        err.checks = lines;
        throw err;
      }}
      return {{ checks: lines, message: `Password changed in RunShore for ${{names.join(", ")}} and tested.` }};
    }});
  }};

  const drawerDbs = (drawer || []).map(''')
edit(F, "save runs Test",
'''      setForm(EMPTY_FORM);
      setNameTouched(false);
      setEditing("");
      return data;
    });
  };
''',
f'''      // {T}: saving tests straight away, so a wrong address or password shows now
      const savedName = editing || data?.database?.name || form.name;
      const pull = form.direction === "pull";
      setForm(EMPTY_FORM);
      setNameTouched(false);
      setEditing("");
      if (!pull) return data;
      try {{
        const t = await testCustomerDatabase(savedName);
        return {{ ...data, checks: [{{ status: "PASS", text: data?.message || `Saved ${{savedName}}.` }}, ...(t.checks || [])], message: `Saved and tested ${{savedName}}.` }};
      }} catch (error) {{
        const err = new Error(`Saved ${{savedName}}, but Test did not pass: ${{error instanceof Error ? error.message : String(error)}}`);
        err.checks = error?.checks || [];
        throw err;
      }}
    }});
  }};
''')
edit(F, "menu handler", '                          else if (a === "edit") startEdit(db);\n',
     '                          else if (a === "edit") startEdit(db);\n'
     f'                          else if (a === "password") openPasswordChange(db); // {T}\n')
edit(F, "menu option",
'''                        <option value="test">Test connection</option>
                        {!db.registered && !Object.values(db.tools || {}).some(Boolean) && <option value="edit">Edit</option>}
''',
'''                        <option value="test">Test connection</option>
                        {db.direction === "pull" && <option value="password">Change password…</option>}
                        {!db.registered && !Object.values(db.tools || {}).some(Boolean) && <option value="edit">Edit</option>}
''')
edit(F, "dialog",
'''                      </select>
                      {backupTarget?.name === db.name && (
''',
f'''                      </select>
                      {{/* {T}: Change password dialog */}}
                      {{pwTarget?.name === db.name && (
                        <div role="presentation" onMouseDown={{(event) => {{ if (event.target === event.currentTarget) closePasswordChange(); }}}} style={{{{ position: "fixed", inset: 0, zIndex: 10000, display: "grid", placeItems: "center", padding: "20px", background: "rgba(0,0,0,0.72)" }}}}>
                          <form role="dialog" aria-modal="true" aria-labelledby="cdb-password-title" onSubmit={{submitPasswordChange}} style={{{{ width: "min(460px, 100%)", display: "flex", flexDirection: "column", gap: "12px", padding: "20px", border: "1px solid #465160", borderRadius: "8px", background: "#202631", color: "#E3E7EC", boxShadow: "0 18px 60px rgba(0,0,0,0.55)", textAlign: "left" }}}}>
                            <div>
                              <h3 id="cdb-password-title" style={{{{ margin: 0, fontSize: "15px" }}}}>Change password · {{db.name}}</h3>
                              <p style={{{{ margin: "7px 0 0", color: "#A4AAB3", fontSize: "12px", lineHeight: 1.5 }}}}>The customer's account <code>{{db.user}}</code> on {{db.location === "this" ? "this machine" : db.host}}:{{db.port}} is the source of truth. When the customer changes its password, enter the new one here. RunShore stores it in RunShore only, never shows it again and never changes the customer's systems. Test runs straight after.</p>
                            </div>
                            <label style={{label}}>New password
                              <input type="password" autoFocus autoComplete="new-password" value={{pwValue}} maxLength={{200}} onChange={{(event) => {{ setPwValue(event.target.value); setPwError(""); }}}} style={{{{ boxSizing: "border-box", width: "100%", padding: "9px 10px", border: "1px solid #465160", borderRadius: "4px", background: "#151A22", color: "#E3E7EC" }}}} />
                            </label>
                            {{sameAccount(db).length > 0 && (
                              <div style={{{{ display: "flex", flexDirection: "column", gap: "6px", fontSize: "12px" }}}}>
                                <span style={{{{ color: "#A4AAB3" }}}}>Same server and account, so the same password:</span>
                                {{sameAccount(db).map((r) => (
                                  <label key={{r.name}} style={{{{ display: "flex", alignItems: "center", gap: "8px" }}}}>
                                    <input type="checkbox" checked={{pwAlso.includes(r.name)}} onChange={{(event) => setPwAlso((cur) => (event.target.checked ? [...cur, r.name] : cur.filter((n) => n !== r.name)))}} />
                                    Also update {{r.name}}
                                  </label>
                                ))}}
                              </div>
                            )}}
                            {{[db, ...sameAccount(db)].some((r) => registeredTools(r).length > 0) && (
                              <label style={{{{ display: "flex", alignItems: "flex-start", gap: "8px", fontSize: "12px" }}}}>
                                <input type="checkbox" checked={{pwRetool}} onChange={{(event) => setPwRetool(event.target.checked)}} />
                                <span>Register the observability tools again so they use the new password too ({{[...new Set([db, ...sameAccount(db)].flatMap(registeredTools))].map((t) => toolLabels[t]).join(", ")}}). Only after Test passes; monitoring pauses for a few seconds.</span>
                              </label>
                            )}}
                            {{pwError && <span style={{{{ color: "#F28B82", fontSize: "12px" }}}}>{{pwError}}</span>}}
                            <div style={{{{ display: "flex", justifyContent: "flex-end", gap: "8px" }}}}>
                              <button type="button" onClick={{closePasswordChange}} style={{{{ ...btn, height: "32px" }}}}>Cancel</button>
                              <button type="submit" disabled={{!pwValue}} style={{{{ ...btn, height: "32px", borderColor: "#2563EB", background: "#1D4ED8", color: "#FFFFFF" }}}}>Save and test</button>
                            </div>
                          </form>
                        </div>
                      )}}
                      {{backupTarget?.name === db.name && (
''')
edit(F, "edit placeholder", 'placeholder={editing ? "leave empty to keep the current password" : ""}',
     'placeholder={editing ? "leave empty to keep it (Actions > Change password also works while registered)" : ""}')

# ---- engine scripts: a refused login says how to fix it ----
HINT = "If the customer changed this account's password, enter the new one in RunShore: Actions > Change password (stored in RunShore only; the customer's systems are not changed)."
R = "observability/pmm/registration/remote"
edit(f"{R}/mysql/customer_db.sh", "hint",
'''Through a Windows port proxy every connection arrives from the Windows host itself."
    fi
''',
f'''Through a Windows port proxy every connection arrives from the Windows host itself."
      warn "{HINT}" # {T}
    fi
''')
edit(f"{R}/postgresql/customer_db.sh", "hint",
     '*"password authentication failed"*|*"authentication failed"*) fail "Login: $CDB_USER was refused (wrong password or account)" ;;',
     f'*"password authentication failed"*|*"authentication failed"*) fail "Login: $CDB_USER was refused (wrong password or account)"; warn "{HINT}" ;; # {T}')
edit(f"{R}/mongodb/customer_db.sh", "hint",
     '*[Aa]uthentication*) fail "Login: $CDB_USER was refused (wrong password, or the account is not in the admin database)";;',
     f'*[Aa]uthentication*) fail "Login: $CDB_USER was refused (wrong password, or the account is not in the admin database)"; warn "{HINT}";; # {T}')
edit(f"{R}/sybase/customer_db.sh", "hint",
     '*[Ll]ogin\\ failed*|*[Aa]uthentication*|*"Login incorrect"*) fail "Login: $CDB_USER was refused (wrong password, or the login does not exist)";;',
     f'*[Ll]ogin\\ failed*|*[Aa]uthentication*|*"Login incorrect"*) fail "Login: $CDB_USER was refused (wrong password, or the login does not exist)"; warn "{HINT}";; # {T}')
print("\n".join(out))
