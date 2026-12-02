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
import CollapsibleSection from "./CollapsibleSection"; // runshore-right-depth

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
      disabled={disabled}
      title={title}
      style={{ display: "inline-flex", alignItems: "center", gap: "8px", margin: 0, background: "transparent", border: "1px solid transparent", borderRadius: "6px", padding: "3px 6px", cursor: disabled ? "default" : "pointer", whiteSpace: "nowrap" }}
      onMouseEnter={(e) => { if (!disabled) e.currentTarget.style.borderColor = "#484F5A"; }}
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
      <span aria-hidden="true" style={{ color: "#79B8FF", fontSize: "12px" }}>›</span>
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
          {single ? `${whereText(dbs[0])}. Tick the observability tools this database should report to, then Apply.` : `Tick the tools to register on: ${dbs.map((d) => d.name).join(", ")}.`}
        </span>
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
              <label style={{ display: "flex", alignItems: "center", gap: "8px", minWidth: "150px", cursor: usable ? "pointer" : "not-allowed", color: "#E3E7EC", fontSize: "11px", fontWeight: 600, opacity: usable ? 1 : 0.6 }}>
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
                else { const t = document.createElement("textarea"); t.value = text; document.body.appendChild(t); t.select(); try { document.execCommand("copy"); done(); } catch (e) { /* ignore */ } document.body.removeChild(t); }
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
