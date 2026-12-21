// runshore-registration-v1: the common observability Registration panel.
// One database can be registered with many observability tools; the user chooses which.
// Used by every workspace's database table:
//   RegistrationCell   -- one line per database row: a lettered square per tool, then the registered tools.
//   RegistrationDrawer -- tick the tools for one database (or several, in bulk) and Apply.
// Apply registers the ticked tools and unregisters the unticked ones (single database),
// or registers the ticked tools on every selected database (bulk). Each tool reports its
// own result, so one failure never hides the others.
// runshore-tool-guard-v1: a tool must be running before a database is registered with it.
// A stopped tool's box is greyed out and the row offers to start it; Stop is offered only
// when no database uses the tool (Stop removes the tool's deployment). The caller supplies `execute`,
// which knows how each workspace registers; this file only decides what to run.
import { useEffect, useState } from "react";
import { OBS_TOOLS, toolAvailability } from "./obsTools";
import CollapsibleSection, { CollapseButton } from "./CollapsibleSection";
import { headerToggle } from "./headerToggle"; // runshore-right-depth; runshore-reg-apps-v1

const TONE = {
  registered: { bg: "#12261E", fg: "#56D364", border: "#1F5133", dot: "●", text: "Registered" },
  not_registered: { bg: "#22252F", fg: "#C9CED5", border: "#484F5A", dot: "○", text: "Not registered" },
  failed: { bg: "#2D1517", fg: "#F28B82", border: "#6B2C2F", dot: "●", text: "Failed" },
  unknown: { bg: "#1F2A3A", fg: "#79B8FF", border: "#2E4A66", dot: "…", text: "Checking" },
  unavailable: { bg: "#1B1F27", fg: "#6B7280", border: "#313742", dot: "–", text: "Not available" },
  stopped: { bg: "#2D2410", fg: "#E3B341", border: "#5C4813", dot: "■", text: "Tool stopped" },
};

const chip = (t) => ({
  display: "inline-flex", alignItems: "center", gap: "4px", padding: "1px 7px", borderRadius: "10px",
  fontSize: "10px", whiteSpace: "nowrap", background: t.bg, color: t.fg, border: `1px solid ${t.border}`,
});
const btn = {
  height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A",
  background: "#272C36", color: "#E3E7EC", fontSize: "11px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)",
};
const btnMain = { ...btn, background: "#246B52", borderColor: "#347D63", color: "#FFFFFF" };
const btnStop = { ...btn, background: "#383C40", borderColor: "#C66A6A", color: "#F0B1B1" }; // runshore-consistent-demo-v1: stop-type

// runshore-reg-apps-v1: the look of DEMO's Apps panel (ClientAppsTab.jsx): same colours, status dots and buttons.
const AC = { text: "#EBEEF1", muted: "#A4AAB3", faint: "#767E89", border: "#313742", row: "#1C222C", ok: "#34D399", warn: "#F59E0B" };
const ENGINE_CHIP = { mysql: ["MySQL", "#D95926"], postgresql: ["PostgreSQL", "#3987E5"], mongodb: ["MongoDB", "#199E70"], sybase: ["SAP ASE", "#C98500"] };
function Dot({ on }) {
  return <span aria-hidden="true" style={{ display: "inline-block", width: 8, height: 8, borderRadius: "50%", marginRight: 6, background: on ? AC.ok : "#4A515C" }} />;
}
function AppBtn({ children, onClick, disabled, tone, title }) {
  const stop = tone === "stop";
  return (
    <button type="button" onClick={onClick} title={title} disabled={disabled}
      style={{ fontFamily: "var(--font-sans)", fontSize: "12px", fontWeight: 500, padding: "5px 10px", borderRadius: 4, cursor: disabled ? "default" : "pointer", whiteSpace: "nowrap",
        color: disabled ? AC.faint : stop ? "#F0B1B1" : "#FFFFFF", background: disabled ? "transparent" : stop ? "#383C40" : "#246B52",
        border: `1px solid ${disabled ? AC.border : stop ? "#C66A6A" : "#347D63"}` }}>
      {children}
    </button>
  );
}
const groupLabel = { fontSize: "11px", color: AC.faint, marginRight: 2 };

// stateKey maps a tool's state (from the caller) and availability to a TONE key.
function stateKey(state, avail) {
  if (!avail.ok) return "unavailable";
  const s = state?.status || "unknown";
  if (s === "not_supported") return "unavailable";
  return TONE[s] ? s : "unknown";
}

// whereText: local (RunShore Kubernetes / cloud) or remote (customer host).
function whereText(db) {
  if (!db) return "";
  if (db.deployed || String(db.owner || "").toLowerCase() === "runshore") {
    const w = String(db.where || "kubernetes").toLowerCase();
    return ["aws", "azure", "gcp"].includes(w) ? `RunShore · ${w.toUpperCase()} (cloud)` : `RunShore · Kubernetes (local)`;
  }
  return `customer · ${db.location === "this" ? "this machine" : `${db.host || "?"}:${db.port || "?"}`} (remote)`;
}

// RegistrationCell: the chips for one database row. Clicking opens the drawer.
export function RegistrationCell({ db, states, isCustomer, onOpen, disabled, toolRunning }) {
  // runshore-obs-cell-v2: one line per row -- a small lettered square per tool (P / N / S, coloured
  // by state), then the tools it is registered with, then ›. Hover shows every tool's state.
  const rows = OBS_TOOLS.map((tool) => {
    const avail = toolAvailability(tool, db, isCustomer);
    const key = stateKey(states?.[tool.id], avail);
    const t = TONE[key !== "registered" && avail.ok && toolRunning && toolRunning(tool.id) === false ? "stopped" : key];
    return { tool, t, avail, reason: avail.ok ? (states?.[tool.id]?.reason || t.text) : avail.reason, registered: key === "registered" };
  });
  const names = rows.filter((r) => r.registered).map((r) => r.tool.label);
  const usable = rows.filter((r) => r.avail.ok).length;
  const title = [`${names.length} of ${usable} available tools registered. Select to manage.`,
    ...rows.map((r) => `${r.tool.label}: ${r.avail.ok ? r.t.text : "not available"}${r.reason && r.reason !== r.t.text ? ` (${r.reason})` : ""}`)].join("\n");
  return (
    <button
      type="button"
      onClick={onOpen}
      disabled={disabled || !onOpen}
      title={onOpen ? title : title.replace("Select to manage.", "Manage: row menu > Register...")}
      style={{ display: "inline-flex", alignItems: "center", gap: "8px", margin: 0, background: "transparent", border: "1px solid transparent", borderRadius: "6px", padding: "3px 6px", cursor: disabled || !onOpen ? "default" : "pointer", whiteSpace: "nowrap", color: "inherit", opacity: 1 }}
      onMouseEnter={(e) => { if (!disabled && onOpen) e.currentTarget.style.borderColor = "#484F5A"; }}
      onMouseLeave={(e) => { e.currentTarget.style.borderColor = "transparent"; }}
    >
      <span style={{ display: "inline-flex", gap: "3px" }}>
        {rows.map(({ tool, t }) => (
          <span key={tool.id} aria-label={`${tool.label}: ${t.text}`}
            style={{ width: "18px", height: "18px", display: "inline-flex", alignItems: "center", justifyContent: "center", borderRadius: "4px", fontSize: "10px", fontWeight: 700, background: t.bg, color: t.fg, border: `1px solid ${t.border}`, opacity: t === TONE.unavailable ? 0.55 : 1 }}>
            {tool.label[0]}
          </span>
        ))}
      </span>
      {onOpen && <span aria-hidden="true" style={{ color: "#79B8FF", fontSize: "12px" }}>›</span>} {/* runshore-reg-apps-v1: no > when the row menu opens registration */}
    </button>
  );
}

// RegistrationDrawer: choose tools for one or more databases, then Apply.
//   dbs        -- databases to act on (one = full control, several = bulk register)
//   statesFor  -- (db) => { toolId: { status, reason } }
//   execute    -- async (db, tool, action) => { ok, message, lines }   action: Test | Register | Unregister
//   onDone     -- called after Apply / Test finished (reload the table)
export function RegistrationDrawer({ styles, dbs, statesFor, isCustomer, execute, onDone, onClose, onBusy, toolRunning, toolInUse, onToolAction, group, fill = false, collapsed: collapsedProp, onToggle, onResult }) {
  const single = dbs.length === 1;
  // runshore-right-depth: collapsible like every panel; with fill it takes the column's remaining
  // height and scrolls inside itself, so the column never runs past the bottom of the workspace.
  const [ownCollapsed, setOwnCollapsed] = useState(false);
  const collapsed = collapsedProp ?? ownCollapsed;
  const toggleCollapsed = onToggle || (() => setOwnCollapsed(!ownCollapsed));
  const [ticks, setTicks] = useState(() => Object.fromEntries(OBS_TOOLS.map((t) => [
    t.id,
    single ? statesFor(dbs[0])?.[t.id]?.status === "registered" : false,
  ])));
  const [running, setRunning] = useState("");
  const [results, setResults] = useState([]);
  // runshore-results-centre: with onResult the results go to the page's central result box, not this panel.
  useEffect(() => {
    if (!onResult || results.length === 0) return;
    const label = { waiting: "WAIT", running: "RUN", ok: "PASS", failed: "FAIL" };
    onResult({
      ok: results.every((x) => x.state === "ok"),
      title: `Registration · ${[...new Set(results.map((x) => x.db.name))].join(", ")}${results.some((x) => x.state === "running" || x.state === "waiting") ? " (running)" : ""}`,
      lines: results.flatMap((x) => [
        { status: label[x.state] || "WARN", text: `${x.action} ${x.tool.label} · ${x.db.name}${x.message ? `  ${x.message}` : ""}` },
        ...(x.lines || []).map((l) => ({ status: l.status, text: `   ${l.text}` })),
      ]),
      message: "",
    });
  }, [results]); // eslint-disable-line react-hooks/exhaustive-deps
  const [confirm, setConfirm] = useState(""); // "Start pmm" / "Stop pmm" while asking
  const [copied, setCopied] = useState(false);
  // runshore-reg-log: while a log is shown the tool list folds away, so the log has the room.
  const [showTools, setShowTools] = useState(false);
  const toolsHidden = results.length > 0 && !showTools;
  const runningOf = (id) => (toolRunning ? toolRunning(id) : null); // true / false / null (unknown)

  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};

  // usableFor: is the tool usable on at least one selected database?
  const usableFor = (tool) => dbs.some((db) => toolAvailability(tool, db, isCustomer).ok);

  // plan lists what Apply will do.
  const plan = [];
  for (const db of dbs) {
    const st = statesFor(db) || {};
    for (const tool of OBS_TOOLS) {
      if (!toolAvailability(tool, db, isCustomer).ok) continue;
      const isReg = st[tool.id]?.status === "registered";
      if (ticks[tool.id] && !isReg && runningOf(tool.id) !== false) plan.push({ db, tool, action: "Register" });
      if (single && !ticks[tool.id] && isReg) plan.push({ db, tool, action: "Unregister" });
    }
  }

  const runSteps = async (steps) => {
    setRunning(steps.length === 1 && steps[0].action === "Test" ? `Test ${steps[0].tool.id}` : "apply");
    onBusy && onBusy(true);
    setShowTools(false); // runshore-reg-log: a new run folds the tools away
    setResults(steps.map((s) => ({ ...s, state: "waiting", message: "" })));
    for (const [i, s] of steps.entries()) {
      setResults((r) => r.map((x, j) => (j === i ? { ...x, state: "running" } : x)));
      let res;
      try {
        res = await execute(s.db, s.tool, s.action);
      } catch (error) {
        res = { ok: false, message: error instanceof Error ? error.message : String(error) };
      }
      const done = res;
      setResults((r) => r.map((x, j) => (j === i ? { ...x, state: done.ok ? "ok" : "failed", message: done.message || "", lines: done.lines || [] } : x)));
    }
    setRunning("");
    onBusy && onBusy(false);
    onDone && (await onDone());
  };

  // runTool starts or stops one tool, then reloads.
  const runTool = async (tool, action) => {
    setConfirm("");
    setRunning(`${action} ${tool.id}`);
    onBusy && onBusy(true);
    const line = { db: { name: "local Kubernetes" }, tool, action, state: "running", message: "" };
    setResults([line]);
    let res;
    try {
      res = await onToolAction(tool, action);
    } catch (error) {
      res = { ok: false, message: error instanceof Error ? error.message : String(error) };
    }
    setResults([{ ...line, state: res.ok ? "ok" : "failed", message: res.message || "" }]);
    setRunning("");
    onBusy && onBusy(false);
    onDone && (await onDone());
  };

  // runshore-reg-apps-v1: one database -- a card per tool, like DEMO's Apps panel; one open at a time (remembered).
  const [openTool, setOpenTool] = useState(() => {
    try { const k = localStorage.getItem("runshore.registration.open"); if (k !== null && (k === "" || OBS_TOOLS.some((t) => t.id === k))) return k; } catch { /* storage unavailable */ }
    return OBS_TOOLS[0].id;
  });
  const toggleTool = (id) => setOpenTool((cur) => { const n = cur === id ? "" : id; try { localStorage.setItem("runshore.registration.open", n); } catch { /* storage unavailable */ } return n; });
  const stepRunning = (tool, action) => results.some((r) => r.tool.id === tool.id && r.action === action && r.state === "running");
  const singleCards = single ? (() => {
    const db = dbs[0];
    const eng = String(db.engine || "").toLowerCase();
    const [engName, engColour] = ENGINE_CHIP[eng] || [db.engine || "", AC.faint];
    const tested = db.deployed ? String(db.status || "").toLowerCase() === "running" : db.lastResult === "OK";
    const testedText = db.deployed ? (tested ? "Database running" : "Database stopped") : !db.lastResult ? "Not tested yet" : tested ? "Connection tested" : "Last test failed";
    return (
      <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
        {OBS_TOOLS.map((tool) => {
          const st = statesFor(db)?.[tool.id];
          const avail = toolAvailability(tool, db, isCustomer);
          const isReg = st?.status === "registered";
          const isRunning = runningOf(tool.id);
          const stopped = isRunning === false;
          const inUse = Boolean(toolInUse && toolInUse(tool.id));
          const busy = Boolean(running);
          const mine = results.some((r) => r.tool.id === tool.id && (r.state === "running" || r.state === "waiting"));
          const shut = openTool !== tool.id && !mine;
          const summary = stopped ? [`${tool.label} stopped`, AC.warn] : isReg ? ["Registered", AC.ok] : !avail.ok ? ["Not available", AC.faint] : ["Not registered", AC.faint];
          const asking = confirm === `Start ${tool.id}` || confirm === `Stop ${tool.id}`;
          return (
            <div key={tool.id} style={{ border: `1px solid ${mine ? "#4B8DCC" : AC.border}`, borderRadius: 6, background: AC.row, padding: "8px 10px", display: "flex", flexDirection: "column", gap: 8 }}>
              <div onClick={headerToggle(() => toggleTool(tool.id))} style={{ display: "flex", alignItems: "center", gap: 8, flexWrap: "wrap", cursor: "pointer", minWidth: 0 }}>
                <span style={{ fontWeight: 700, fontSize: "12px", color: AC.text, flex: "1 1 0", minWidth: 0, overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}>{tool.label}</span>
                <span title={db.name} style={{ display: "inline-flex", alignItems: "center", gap: 6, flex: "0 0 auto", whiteSpace: "nowrap", fontSize: "11px", color: AC.text, border: `1px solid ${AC.border}`, borderRadius: 4, padding: "2px 7px" }}>
                  <span style={{ width: 9, height: 9, borderRadius: 2, background: engColour }} />{engName}
                </span>
                <span style={{ flex: "0 0 auto" }}><CollapseButton collapsed={shut} onToggle={() => toggleTool(tool.id)} label={tool.label} /></span>
                {shut && <span style={{ width: "100%", fontSize: "11px", color: summary[1] }}><Dot on={summary[1] === AC.ok} />{summary[0]}</span>}
                {!shut && (
                  <span style={{ display: "flex", flexWrap: "wrap", gap: "4px 12px", width: "100%", fontSize: "11px", color: AC.muted }}>
                    {/* in the order each depends on the one before, as in Apps */}
                    {isRunning !== null && <span title="Is the tool itself running on local Kubernetes?"><Dot on={isRunning} />{tool.label} {isRunning ? "running" : "stopped"}</span>}
                    <span title={db.lastChecked ? `Last checked ${db.lastChecked}` : ""}><Dot on={tested} />{testedText}</span>
                    <span title={st?.reason || ""}><Dot on={isReg} />{isReg ? "Registered" : "Not registered"}</span>
                  </span>
                )}
              </div>
              {!shut && !avail.ok && !isReg && <div style={{ fontSize: "11px", color: AC.warn }}>{avail.reason}</div>}
              {!shut && asking && (
                <div style={{ display: "flex", alignItems: "center", gap: 6, flexWrap: "wrap", fontSize: "11px", color: AC.muted }}>
                  <span style={{ flexBasis: "100%" }}>{confirm.startsWith("Stop") ? `Stop removes the ${tool.label} deployment (DESTROY). No database is registered with it.` : `Start ${tool.label} on local Kubernetes? Output appears in the Activity log.`}</span>
                  <AppBtn tone={confirm.startsWith("Stop") ? "stop" : undefined} onClick={() => runTool(tool, confirm.split(" ")[0])} disabled={busy}>Yes, {confirm.split(" ")[0].toLowerCase()}</AppBtn>
                  <AppBtn tone="stop" onClick={() => setConfirm("")} disabled={busy}>Cancel</AppBtn>
                </div>
              )}
              {!shut && !asking && (
                <div style={{ display: "flex", alignItems: "center", gap: 6, flexWrap: "wrap" }}>
                  {onToolAction && isRunning !== null && (
                    <>
                      <span style={groupLabel}>Tool</span>
                      <AppBtn onClick={() => setConfirm(`Start ${tool.id}`)} disabled={busy || isRunning !== false}>{running === `Start ${tool.id}` ? "Starting…" : "Start"}</AppBtn>
                      <AppBtn tone="stop" onClick={() => setConfirm(`Stop ${tool.id}`)} disabled={busy || isRunning !== true || inUse} title={inUse ? `A database is still registered with ${tool.label}: unregister it first.` : undefined}>{running === `Stop ${tool.id}` ? "Stopping…" : "Stop"}</AppBtn>
                      <span style={{ flexBasis: "100%", height: 0 }} />
                    </>
                  )}
                  <span style={groupLabel}>Registration</span>
                  <AppBtn onClick={() => runSteps([{ db, tool, action: "Register" }])} disabled={busy || !avail.ok || stopped || isReg} title={stopped ? `Start ${tool.label} first.` : !avail.ok ? avail.reason : undefined}>{stepRunning(tool, "Register") ? "Registering…" : "Register"}</AppBtn>
                  <AppBtn tone="stop" onClick={() => runSteps([{ db, tool, action: "Unregister" }])} disabled={busy || !isReg}>{stepRunning(tool, "Unregister") ? "Unregistering…" : "Unregister"}</AppBtn>
                  <AppBtn onClick={() => runSteps([{ db, tool, action: "Test" }])} disabled={busy || !avail.ok || stopped}>{running === `Test ${tool.id}` ? "Testing…" : "Test"}</AppBtn>
                </div>
              )}
            </div>
          );
        })}
        <div style={{ fontSize: "11px", color: AC.faint }}>{db.lastChecked ? `Status checked ${db.lastChecked}` : "Not checked yet: Test connection first"}</div>
      </div>
    );
  })() : null;

  const heading = single ? `Registration · ${dbs[0].name}` : `Registration · ${dbs.length} databases`;
  const resultColour = { waiting: "#A4AAB3", running: "#79B8FF", ok: "#56D364", failed: "#F28B82" };
  const resultText = { waiting: "Waiting", running: "Running…", ok: "Done", failed: "Failed" };

  return (
    <CollapsibleSection id="registration" group={group} collapsed={collapsed} onToggle={toggleCollapsed} aria-label={heading}
      style={{ ...panel, borderColor: "#2E4A66", ...(fill ? { flex: collapsed ? "0 0 auto" : "1 1 0", minHeight: 0 } : { flexShrink: 0 }) }}>
      <div style={{ ...header, flexShrink: 0 }}>
        <h3 style={title}>{heading}</h3>
        <button type="button" style={btn} disabled={Boolean(running)} onClick={(e) => { e.stopPropagation(); onClose(); }}>✕ Close</button>
      </div>

      <div style={{ padding: "10px 12px", display: "grid", gap: "8px", alignContent: "start", ...(fill ? { flex: "1 1 auto", minHeight: 0, overflowY: "auto" } : {}) }}>
        <span style={{ color: "#A4AAB3", fontSize: "11px" }}>
          {single ? `${whereText(dbs[0])}. Open a tool to test, register or unregister this database.` : `Tick the tools to register on: ${dbs.map((d) => d.name).join(", ")}.`}
        </span>
        {single ? singleCards : (<>{/* runshore-reg-apps-v1: several databases keep tick + Apply */}
        {toolsHidden && (
          <button type="button" style={{ ...btn, justifySelf: "start" }} onClick={() => setShowTools(true)}>Show tools ({OBS_TOOLS.length})</button>
        )}
        {!toolsHidden && OBS_TOOLS.map((tool) => {
          const usable = usableFor(tool);
          const st = single ? statesFor(dbs[0])?.[tool.id] : null;
          const avail = single ? toolAvailability(tool, dbs[0], isCustomer) : { ok: usable, reason: usable ? "" : `${tool.label} is not available for the selected databases.` };
          const t = TONE[single ? stateKey(st, avail) : usable ? "not_registered" : "unavailable"];
          const isRunning = runningOf(tool.id);
          // runshore-shared-tools (G6): a tool's state and Start/Stop are platform actions, shown for
          // every tool; registering stays off until the tool has an adapter for this engine.
          const stopped = isRunning === false;
          const canStop = isRunning === true && onToolAction && !(toolInUse && toolInUse(tool.id));
          return (
            <div key={tool.id} style={{ display: "flex", alignItems: "center", gap: "8px 12px", flexWrap: "wrap", padding: "8px 10px", border: "1px solid #313742", borderRadius: "6px", background: ticks[tool.id] ? "#1B2433" : "#1B1F27" }}>
              <label style={{ display: "flex", alignItems: "center", gap: "8px", minWidth: "150px", cursor: usable ? "pointer" : "not-allowed", color: "#E3E7EC", fontSize: "11px", fontWeight: 500, opacity: usable ? 1 : 0.6 }}>
                <input
                  type="checkbox"
                  checked={Boolean(ticks[tool.id]) && usable && !stopped}
                  disabled={!usable || stopped || Boolean(running)}
                  title={stopped ? `Start ${tool.label} first.` : undefined}
                  onChange={(e) => setTicks((cur) => ({ ...cur, [tool.id]: e.target.checked }))}
                />
                {tool.label}
              </label>
              {single && <span style={chip(t)}><span aria-hidden="true">{t.dot}</span>{t.text}</span>}
              {isRunning !== null && (
                <span style={chip(isRunning ? TONE.registered : TONE.stopped)} title="Is the tool itself running on local Kubernetes?">{isRunning ? "Running" : "Stopped"}</span>
              )}
              <span style={{ color: "#A4AAB3", fontSize: "11px", flex: "1 1 160px", minWidth: 0 }}>
                {confirm === `Start ${tool.id}` ? `Start ${tool.label} on local Kubernetes? Output appears in the Activity log.`
                  : confirm === `Stop ${tool.id}` ? `Stop removes the ${tool.label} deployment (DESTROY). No database is registered with it.`
                  : stopped ? `${tool.label} is not running. Start ${tool.label}?${avail.ok ? "" : ` (${avail.reason})`}`
                  : !avail.ok ? avail.reason
                  : (st?.reason || "")}
              </span>
              {(confirm === `Start ${tool.id}` || confirm === `Stop ${tool.id}`) ? (
                <>
                  <button type="button" style={confirm.startsWith("Stop") ? btnStop : btnMain} disabled={Boolean(running)} onClick={() => runTool(tool, confirm.split(" ")[0])}>Yes, {confirm.split(" ")[0].toLowerCase()}</button>
                  <button type="button" style={btn} disabled={Boolean(running)} onClick={() => setConfirm("")}>Cancel</button>
                </>
              ) : stopped && onToolAction ? (
                <button type="button" style={btnMain} disabled={Boolean(running)} onClick={() => setConfirm(`Start ${tool.id}`)}>
                  {running === `Start ${tool.id}` ? "Starting…" : `Start ${tool.label}`}
                </button>
              ) : canStop ? (
                <button type="button" style={btnStop} disabled={Boolean(running)} onClick={() => setConfirm(`Stop ${tool.id}`)}>
                  {running === `Stop ${tool.id}` ? "Stopping…" : "Stop"}
                </button>
              ) : null}
              {single && avail.ok && !stopped && (
                <button type="button" style={btn} disabled={Boolean(running)} onClick={() => runSteps([{ db: dbs[0], tool, action: "Test" }])}>
                  {running === `Test ${tool.id}` ? "Testing…" : "Test"}
                </button>
              )}
            </div>
          );
        })}

        <div style={{ display: "flex", alignItems: "center", gap: "12px", flexWrap: "wrap", marginTop: "4px" }}>
          <button type="button" style={plan.length && !running ? btnMain : { ...btnMain, opacity: 0.5, cursor: "not-allowed" }} disabled={!plan.length || Boolean(running)} onClick={() => runSteps(plan)}>
            {running === "apply" ? "Applying…" : `Apply${plan.length ? ` (${plan.length})` : ""}`}
          </button>
          <span style={{ color: "#A4AAB3", fontSize: "11px" }}>
            {plan.length
              ? plan.map((p) => `${p.action} ${p.tool.label}${single ? "" : ` on ${p.db.name}`}`).join(" · ")
              : "Nothing to change."}
          </span>
        </div>

        </>)}

        {results.length > 0 && !onResult && (
          <div style={{ marginTop: "4px", padding: "0 10px 8px", border: "1px solid #313742", borderRadius: "6px", fontFamily: "var(--font-mono, monospace)", fontSize: "11px", lineHeight: 1.8 }}>
            <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", gap: "8px", position: "sticky", top: "-10px", zIndex: 1, background: "#22252F", padding: "6px 0", fontFamily: "var(--font-sans)" }}>
              <span style={{ color: "#A4AAB3" }}>Log</span>
              <span style={{ display: "inline-flex", gap: "6px" }}>
              <button type="button" style={btn} onClick={() => {
                const text = [heading, ...results.flatMap((r) => [
                  `${resultText[r.state]}  ${r.action} ${r.tool.label} · ${r.db.name}${r.message ? `  ${r.message}` : ""}`,
                  ...(r.lines || []).map((l) => `  ${l.status}  ${l.text}`),
                ])].join("\n");
                const done = () => { setCopied(true); setTimeout(() => setCopied(false), 1500); };
                if (navigator.clipboard && window.isSecureContext) navigator.clipboard.writeText(text).then(done).catch(() => {});
                else { const t = document.createElement("textarea"); t.value = text; document.body.appendChild(t); t.select(); try { document.execCommand("copy"); done(); } catch { /* ignore */ } document.body.removeChild(t); }
              }}>{copied ? "Copied" : "Copy log"}</button>
              <button type="button" style={btn} disabled={Boolean(running)} onClick={() => { setResults([]); setShowTools(false); }}>Clear</button>
              </span>
            </div>
            {results.map((r, i) => (
              <div key={i}>
                <span style={{ color: resultColour[r.state] }}>{resultText[r.state]}</span>{"  "}
                {r.action} {r.tool.label} · {r.db.name}
                {r.message ? <span style={{ color: "#C9CED5" }}>{"  "}{r.message}</span> : null}
                {(r.lines || []).map((line, k) => (
                  <div key={k} style={{ paddingLeft: "16px" }}>
                    <span style={{ color: line.status === "PASS" ? "#56D364" : line.status === "WARN" ? "#E3B341" : "#F28B82" }}>{line.status}</span>{"  "}{line.text}
                  </div>
                ))}
              </div>
            ))}
          </div>
        )}
      </div>
    </CollapsibleSection>
  );
}
