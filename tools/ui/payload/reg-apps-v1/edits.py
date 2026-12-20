#!/usr/bin/env python3
"""reg-apps-v1 (12 Dec 2026): the Registration panel looks and works like DEMO's Apps panel.
  ObsRegistration.jsx (shared by every workspace):
    - one database: a card per tool (PMM, New Relic, Splunk), one open at a time (remembered); closed = a summary
      line; open = what each step depends on (tool running -> connection tested -> registered) and the actions
      grouped as Tool (Start, Stop) and Registration (Register, Unregister, Test); "Status checked" at the foot.
      Several databases (bulk) keep tick + Apply.
    - RegistrationCell: without onOpen it is status only (no blue >, not clickable).
  CustomerDatabasesPanel.jsx (Customer and Inhouse):
    - the P N S cell is status only; the row menu has "Register..." under Test connection (both row menus);
    - DEMO the same (consistency, 06:25): its rows get the same row menu, with Register...; no blue > anywhere.
    - registration results go to the Activity feed, as Apps runs do.
Usage: python3 edits.py <repo-root>. Needs cdb-password-v1 and the actions-dots change applied first."""
import sys
from pathlib import Path
root = Path(sys.argv[1]); out = []
T = "runshore-reg-apps-v1"

def edit(rel, label, old, new, count=1):
    p = root / rel; t = p.read_text()
    if new in t: out.append(f"  SKIP  {rel.split('/')[-1]}: {label} already applied"); return
    n = t.count(old)
    if n != count: print(f"  FAIL  {rel}: {label}: anchor found {n} times (expected {count})"); sys.exit(1)
    p.write_text(t.replace(old, new)); out.append(f"  OK    {rel.split('/')[-1]}: {label}")

O = "ui/frontend/src/components/shared/ObsRegistration.jsx"
C = "ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx"
if "actionsMenu" not in (root / C).read_text():
    print("  FAIL  the actions-dots change is not applied; run runshore-v2-cdb-actions-dots-v1 first"); sys.exit(1)

# ---------------- ObsRegistration.jsx ----------------
edit(O, "imports", 'import CollapsibleSection from "./CollapsibleSection"; // runshore-right-depth\n',
     'import CollapsibleSection, { CollapseButton, headerToggle } from "./CollapsibleSection"; // runshore-right-depth; ' + T + "\n")
edit(O, "Apps look (colours, dot, buttons)", "// stateKey maps a tool's state",
f'''// {T}: the look of DEMO's Apps panel (ClientAppsTab.jsx): same colours, status dots and buttons.
const AC = {{ text: "#EBEEF1", muted: "#A4AAB3", faint: "#767E89", border: "#313742", row: "#1C222C", ok: "#34D399", warn: "#F59E0B" }};
const ENGINE_CHIP = {{ mysql: ["MySQL", "#D95926"], postgresql: ["PostgreSQL", "#3987E5"], mongodb: ["MongoDB", "#199E70"], sybase: ["SAP ASE", "#C98500"] }};
function Dot({{ on }}) {{
  return <span aria-hidden="true" style={{{{ display: "inline-block", width: 8, height: 8, borderRadius: "50%", marginRight: 6, background: on ? AC.ok : "#4A515C" }}}} />;
}}
function AppBtn({{ children, onClick, disabled, tone, title }}) {{
  const stop = tone === "stop";
  return (
    <button type="button" onClick={{onClick}} title={{title}} disabled={{disabled}}
      style={{{{ fontFamily: "var(--font-sans)", fontSize: "12px", fontWeight: 500, padding: "5px 10px", borderRadius: 4, cursor: disabled ? "default" : "pointer", whiteSpace: "nowrap",
        color: disabled ? AC.faint : stop ? "#F0B1B1" : "#FFFFFF", background: disabled ? "transparent" : stop ? "#383C40" : "#246B52",
        border: `1px solid ${{disabled ? AC.border : stop ? "#C66A6A" : "#347D63"}}` }}}}>
      {{children}}
    </button>
  );
}}
const groupLabel = {{ fontSize: "11px", color: AC.faint, marginRight: 2 }};

// stateKey maps a tool's state''')
# RegistrationCell: status only without onOpen
edit(O, "cell: clickable only with onOpen",
'''      onClick={onOpen}
      disabled={disabled}
      title={title}
      style={{ display: "inline-flex", alignItems: "center", gap: "8px", margin: 0, background: "transparent", border: "1px solid transparent", borderRadius: "6px", padding: "3px 6px", cursor: disabled ? "default" : "pointer", whiteSpace: "nowrap" }}
      onMouseEnter={(e) => { if (!disabled) e.currentTarget.style.borderColor = "#484F5A"; }}''',
'''      onClick={onOpen}
      disabled={disabled || !onOpen}
      title={onOpen ? title : title.replace("Select to manage.", "Manage: row menu > Register...")}
      style={{ display: "inline-flex", alignItems: "center", gap: "8px", margin: 0, background: "transparent", border: "1px solid transparent", borderRadius: "6px", padding: "3px 6px", cursor: disabled || !onOpen ? "default" : "pointer", whiteSpace: "nowrap", color: "inherit", opacity: 1 }}
      onMouseEnter={(e) => { if (!disabled && onOpen) e.currentTarget.style.borderColor = "#484F5A"; }}''')
edit(O, "cell: > only with onOpen",
     '      <span aria-hidden="true" style={{ color: "#79B8FF", fontSize: "12px" }}>›</span>\n',
     f'      {{onOpen && <span aria-hidden="true" style={{{{ color: "#79B8FF", fontSize: "12px" }}}}>›</span>}} {{/* {T}: no > when the row menu opens registration */}}\n')
# Apps-style cards for one database
edit(O, "cards for one database", "  const heading = single ? `Registration · ${dbs[0].name}` : `Registration · ${dbs.length} databases`;\n",
f'''  // {T}: one database -- a card per tool, like DEMO's Apps panel; one open at a time (remembered).
  const [openTool, setOpenTool] = useState(() => {{
    try {{ const k = localStorage.getItem("runshore.registration.open"); if (k !== null && (k === "" || OBS_TOOLS.some((t) => t.id === k))) return k; }} catch {{ /* storage unavailable */ }}
    return OBS_TOOLS[0].id;
  }});
  const toggleTool = (id) => setOpenTool((cur) => {{ const n = cur === id ? "" : id; try {{ localStorage.setItem("runshore.registration.open", n); }} catch {{ /* storage unavailable */ }} return n; }});
  const stepRunning = (tool, action) => results.some((r) => r.tool.id === tool.id && r.action === action && r.state === "running");
  const singleCards = single ? (() => {{
    const db = dbs[0];
    const eng = String(db.engine || "").toLowerCase();
    const [engName, engColour] = ENGINE_CHIP[eng] || [db.engine || "", AC.faint];
    const tested = db.deployed ? String(db.status || "").toLowerCase() === "running" : db.lastResult === "OK";
    const testedText = db.deployed ? (tested ? "Database running" : "Database stopped") : !db.lastResult ? "Not tested yet" : tested ? "Connection tested" : "Last test failed";
    return (
      <div style={{{{ display: "flex", flexDirection: "column", gap: 8 }}}}>
        {{OBS_TOOLS.map((tool) => {{
          const st = statesFor(db)?.[tool.id];
          const avail = toolAvailability(tool, db, isCustomer);
          const isReg = st?.status === "registered";
          const isRunning = runningOf(tool.id);
          const stopped = isRunning === false;
          const inUse = Boolean(toolInUse && toolInUse(tool.id));
          const busy = Boolean(running);
          const mine = results.some((r) => r.tool.id === tool.id && (r.state === "running" || r.state === "waiting"));
          const shut = openTool !== tool.id && !mine;
          const summary = stopped ? [`${{tool.label}} stopped`, AC.warn] : isReg ? ["Registered", AC.ok] : !avail.ok ? ["Not available", AC.faint] : ["Not registered", AC.faint];
          const asking = confirm === `Start ${{tool.id}}` || confirm === `Stop ${{tool.id}}`;
          return (
            <div key={{tool.id}} style={{{{ border: `1px solid ${{mine ? "#4B8DCC" : AC.border}}`, borderRadius: 6, background: AC.row, padding: "8px 10px", display: "flex", flexDirection: "column", gap: 8 }}}}>
              <div onClick={{headerToggle(() => toggleTool(tool.id))}} style={{{{ display: "flex", alignItems: "center", gap: 8, flexWrap: "wrap", cursor: "pointer", minWidth: 0 }}}}>
                <span style={{{{ fontWeight: 700, fontSize: "12px", color: AC.text, flex: "1 1 0", minWidth: 0, overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}}}>{{tool.label}}</span>
                <span title={{db.name}} style={{{{ display: "inline-flex", alignItems: "center", gap: 6, flex: "0 0 auto", whiteSpace: "nowrap", fontSize: "11px", color: AC.text, border: `1px solid ${{AC.border}}`, borderRadius: 4, padding: "2px 7px" }}}}>
                  <span style={{{{ width: 9, height: 9, borderRadius: 2, background: engColour }}}} />{{engName}}
                </span>
                <span style={{{{ flex: "0 0 auto" }}}}><CollapseButton collapsed={{shut}} onToggle={{() => toggleTool(tool.id)}} label={{tool.label}} /></span>
                {{shut && <span style={{{{ width: "100%", fontSize: "11px", color: summary[1] }}}}><Dot on={{summary[1] === AC.ok}} />{{summary[0]}}</span>}}
                {{!shut && (
                  <span style={{{{ display: "flex", flexWrap: "wrap", gap: "4px 12px", width: "100%", fontSize: "11px", color: AC.muted }}}}>
                    {{/* in the order each depends on the one before, as in Apps */}}
                    {{isRunning !== null && <span title="Is the tool itself running on local Kubernetes?"><Dot on={{isRunning}} />{{tool.label}} {{isRunning ? "running" : "stopped"}}</span>}}
                    <span title={{db.lastChecked ? `Last checked ${{db.lastChecked}}` : ""}}><Dot on={{tested}} />{{testedText}}</span>
                    <span title={{st?.reason || ""}}><Dot on={{isReg}} />{{isReg ? "Registered" : "Not registered"}}</span>
                  </span>
                )}}
              </div>
              {{!shut && !avail.ok && !isReg && <div style={{{{ fontSize: "11px", color: AC.warn }}}}>{{avail.reason}}</div>}}
              {{!shut && asking && (
                <div style={{{{ display: "flex", alignItems: "center", gap: 6, flexWrap: "wrap", fontSize: "11px", color: AC.muted }}}}>
                  <span style={{{{ flexBasis: "100%" }}}}>{{confirm.startsWith("Stop") ? `Stop removes the ${{tool.label}} deployment (DESTROY). No database is registered with it.` : `Start ${{tool.label}} on local Kubernetes? Output appears in the Activity log.`}}</span>
                  <AppBtn tone={{confirm.startsWith("Stop") ? "stop" : undefined}} onClick={{() => runTool(tool, confirm.split(" ")[0])}} disabled={{busy}}>Yes, {{confirm.split(" ")[0].toLowerCase()}}</AppBtn>
                  <AppBtn tone="stop" onClick={{() => setConfirm("")}} disabled={{busy}}>Cancel</AppBtn>
                </div>
              )}}
              {{!shut && !asking && (
                <div style={{{{ display: "flex", alignItems: "center", gap: 6, flexWrap: "wrap" }}}}>
                  {{onToolAction && isRunning !== null && (
                    <>
                      <span style={{groupLabel}}>Tool</span>
                      <AppBtn onClick={{() => setConfirm(`Start ${{tool.id}}`)}} disabled={{busy || isRunning !== false}}>{{running === `Start ${{tool.id}}` ? "Starting…" : "Start"}}</AppBtn>
                      <AppBtn tone="stop" onClick={{() => setConfirm(`Stop ${{tool.id}}`)}} disabled={{busy || isRunning !== true || inUse}} title={{inUse ? `A database is still registered with ${{tool.label}}: unregister it first.` : undefined}}>{{running === `Stop ${{tool.id}}` ? "Stopping…" : "Stop"}}</AppBtn>
                      <span style={{{{ flexBasis: "100%", height: 0 }}}} />
                    </>
                  )}}
                  <span style={{groupLabel}}>Registration</span>
                  <AppBtn onClick={{() => runSteps([{{ db, tool, action: "Register" }}])}} disabled={{busy || !avail.ok || stopped || isReg}} title={{stopped ? `Start ${{tool.label}} first.` : !avail.ok ? avail.reason : undefined}}>{{stepRunning(tool, "Register") ? "Registering…" : "Register"}}</AppBtn>
                  <AppBtn tone="stop" onClick={{() => runSteps([{{ db, tool, action: "Unregister" }}])}} disabled={{busy || !isReg}}>{{stepRunning(tool, "Unregister") ? "Unregistering…" : "Unregister"}}</AppBtn>
                  <AppBtn onClick={{() => runSteps([{{ db, tool, action: "Test" }}])}} disabled={{busy || !avail.ok || stopped}}>{{running === `Test ${{tool.id}}` ? "Testing…" : "Test"}}</AppBtn>
                </div>
              )}}
            </div>
          );
        }})}}
        <div style={{{{ fontSize: "11px", color: AC.faint }}}}>{{db.lastChecked ? `Status checked ${{db.lastChecked}}` : "Not checked yet: Test connection first"}}</div>
      </div>
    );
  }})() : null;

  const heading = single ? `Registration · ${{dbs[0].name}}` : `Registration · ${{dbs.length}} databases`;
''')
edit(O, "intro text",
     "{single ? `${whereText(dbs[0])}. Tick the observability tools this database should report to, then Apply.`",
     "{single ? `${whereText(dbs[0])}. Open a tool to test, register or unregister this database.`")
edit(O, "single uses the cards (start)",
'''        {toolsHidden && (
          <button type="button" style={{ ...btn, justifySelf: "start" }} onClick={() => setShowTools(true)}>Show tools ({OBS_TOOLS.length})</button>
        )}
''',
f'''        {{single ? singleCards : (<>{{/* {T}: several databases keep tick + Apply */}}
        {{toolsHidden && (
          <button type="button" style={{{{ ...btn, justifySelf: "start" }}}} onClick={{() => setShowTools(true)}}>Show tools ({{OBS_TOOLS.length}})</button>
        )}}
''')
edit(O, "single uses the cards (end)",
     "        {results.length > 0 && !onResult && (",
     "        </>)}\n\n        {results.length > 0 && !onResult && (")

# ---------------- CustomerDatabasesPanel.jsx ----------------
edit(C, "openRegistration", "  const openPasswordChange = (db) => {\n",
     f"  // {T}: Customer and Inhouse open registration from the row menu (Register...)\n"
     "  const openRegistration = (db) => { setDrawer([db.name]); setDrawerCollapsed(false); setAdminCollapsed(true); };\n"
     "  const openPasswordChange = (db) => {\n")
edit(C, "P N S status only, every workspace",
     "disabled={regBusy || Boolean(busy)} onOpen={() => { setDrawer([db.name]); setDrawerCollapsed(false); setAdminCollapsed(true); }} />}",
     "disabled={regBusy || Boolean(busy)} />}{/* " + T + ": P N S is status only; Register... is in the row menu */}")
edit(C, "Actions column in DEMO too",
     "  const showActions = live || rows.some((db) => !isDemoRow(db));\n",
     f"  const showActions = true; // {T}: every workspace has the row menu (Register... lives there)\n")
edit(C, "DEMO rows: row menu with Register...",
     '''                      <span style={{ color: "#A4AAB3" }}>{db.deployed ? "Deploy and destroy below" : "-"}</span>''',
     f'''                      <div style={{{{ display: "flex", justifyContent: "center" }}}}>{{/* {T} */}}
                        <select aria-label={{`Actions for ${{db.name}}`}} title="Register (deploy and destroy are in Choose database)" value="" disabled={{Boolean(busy) || regBusy || !db.deployed}}
                          style={{actionsMenu(false)}} onChange={{(e) => {{ if (e.target.value === "register") openRegistration(db); }}}}>
                          <option value="" disabled>⋯</option>
                          <option value="register">Register…</option>
                        </select>
                      </div>''')
edit(C, "menu: Register... (records)",
'''                        <option value="test">Test connection</option>
                        {db.direction === "pull" && <option value="password">Change password…</option>}
''',
'''                        <option value="test">Test connection</option>
                        <option value="register">Register…</option>
                        {db.direction === "pull" && <option value="password">Change password…</option>}
''')
edit(C, "menu handler (records)",
     '                          else if (a === "password") openPasswordChange(db); // runshore-cdb-password-v1\n',
     '                          else if (a === "password") openPasswordChange(db); // runshore-cdb-password-v1\n'
     f'                          else if (a === "register") openRegistration(db); // {T}\n')
edit(C, "menu: Register... (copies)",
     '                        {!db.pending && db.copy === "running" && <option value="test">Test connection</option>}\n',
     '                        {!db.pending && db.copy === "running" && <option value="test">Test connection</option>}\n'
     '                        {!db.pending && <option value="register">Register…</option>}\n')
edit(C, "menu handler (copies)",
     '                          else if (a === "drop") setConfirmDrop(db.name);\n',
     '                          else if (a === "drop") setConfirmDrop(db.name);\n'
     f'                          else if (a === "register") openRegistration(db); // {T}\n')
edit(C, "results to the Activity feed",
     "          onClose={() => setDrawer(null)}\n",
     f"          onClose={{() => setDrawer(null)}}\n          onResult={{onResult || undefined}} // {T}: results go to the Activity feed, as Apps runs do\n")
print("\n".join(out))
