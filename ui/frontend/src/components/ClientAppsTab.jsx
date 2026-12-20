// ClientAppsTab: the Apps tab (dbplat-client-apps).
//
// The client applications that run against the RunShore databases on the local
// Kubernetes scope (minikube): WordPress -> MySQL, IDURAR -> MongoDB,
// Django -> PostgreSQL, Customer Orders (Spring Boot) -> SAP ASE.
//
// Status: GET /api/v1/client-apps every 5 s while the tab is open (ports and
// workload PID files only; no script runs). Actions: POST
// /api/v1/client-apps/<app>/<start|stop|workload-start|workload-stop>, which
// run the existing apps scripts in the background; the run's
// output is followed here through GET /api/v1/client-apps/executions/<id>.
// Database deployed or not: from the container inventory the UI already keeps (the same check
// as the DATABASE panel: pods in the database's namespace), on the Kubernetes scope only.
// Backend: ui/backend/routes/client_apps.go.
import { useCallback, useEffect, useRef, useState } from "react";
import { CollapseButton } from "./shared/CollapsibleSection";
import { headerToggle } from "./shared/headerToggle"; // runshore-collapse-end
import { BACKEND_ORIGIN } from "../services/hosts"; // dbplat-same-host-api
import useFitToWindow from "./shared/useFitToWindow"; // runshore-fit-window

const API = `${BACKEND_ORIGIN}/api/v1/client-apps`;
const SANS = "var(--font-sans)";
const MONO = '"SF Mono","JetBrains Mono","Fira Code","Cascadia Code",Consolas,Menlo,monospace';
const C = { text: "#EBEEF1", muted: "#A4AAB3", faint: "#767E89", border: "#313742", row: "#1C222C", code: "#171A21", link: "#7DB3E8", ok: "#34D399", bad: "#F87171", warn: "#F59E0B" };
// Same database colours as TIMINGS.
const DB_COLOR = { MySQL: "#D95926", PostgreSQL: "#3987E5", MongoDB: "#199E70", "SAP ASE": "#C98500" };
// Namespaces of the RunShore databases (shared/env/*.env).
const DB_NS = { MySQL: "mysql", PostgreSQL: "postgres", MongoDB: "mongodb", "SAP ASE": "sybase" };
const STATUS_LABEL = { running: "Running", success: "Success", error: "Failed", skipped: "Skipped" };
const ACTION_LABEL = { start: "Start", stop: "Stop", "workload-start": "Start workload", "workload-stop": "Stop workload" };
const POLL_MS = 5000;

function Dot({ on }) {
  return <span aria-hidden="true" style={{ display: "inline-block", width: 8, height: 8, borderRadius: "50%", marginRight: 6, background: on ? C.ok : "#4A515C" }} />;
}

function Btn({ children, onClick, disabled, tone, title }) {
  const stop = tone === "stop";
  return (
    <button
      type="button"
      onClick={onClick}
      title={title}
      disabled={disabled}
      style={{
        fontFamily: SANS, fontSize: "12px", fontWeight: 500, padding: "5px 10px", borderRadius: 4,
        cursor: disabled ? "default" : "pointer", whiteSpace: "nowrap",
        color: disabled ? C.faint : stop ? "#F0B1B1" : "#FFFFFF",
        background: disabled ? "transparent" : stop ? "#383C40" : "#246B52",
        border: `1px solid ${disabled ? C.border : stop ? "#C66A6A" : "#347D63"}`,
      }}
    >
      {children}
    </button>
  );
}

// runshore-apps-panel: compact = the layout for DEMO's right-hand Apps panel (narrow column).
export default function ClientAppsTab({ containerList = [], domainScope = "", compact = false, onRun = null }) {
  // runshore-fit-screen: which app cards are open in the compact panel (closed by default, remembered).
  const [open, setOpen] = useState(() => { try { const o = JSON.parse(localStorage.getItem("runshore.apps.open") || "{}"); const first = Object.keys(o).find((k) => o[k]); return first ? { [first]: true } : {}; } catch { return {}; } });
  const listRef = useRef(null);
  const listMax = useFitToWindow(listRef, 56);   // 56: room for the "Status checked" line and the panel edge
  // runshore-apps-accordion: one app open at a time -- opening an app closes the others.
  const toggle = (id) => setOpen((o) => { const n = o[id] ? {} : { [id]: true }; try { localStorage.setItem("runshore.apps.open", JSON.stringify(n)); } catch { /* storage unavailable */ } return n; });
  const [apps, setApps] = useState([]);
  const [error, setError] = useState("");
  const [checkedAt, setCheckedAt] = useState(null);
  const [run, setRun] = useState(null); // { appId, appName, action, status, output, startedAt }
  const [copied, setCopied] = useState(false);
  const outRef = useRef(null);
  const alive = useRef(true);

  const refresh = useCallback(async () => {
    try {
      const r = await fetch(API);
      if (!r.ok) throw new Error(`HTTP ${r.status}`);
      const body = await r.json();
      if (!alive.current) return;
      setApps(body.apps || []);
      setCheckedAt(new Date());
      setError("");
    } catch (e) {
      if (alive.current) setError(`Cannot reach the backend (${e.message}). Is RunShore running?`);
    }
  }, []);

  useEffect(() => {
    alive.current = true;
    refresh();
    const t = setInterval(refresh, POLL_MS);
    return () => { alive.current = false; clearInterval(t); };
  }, [refresh]);

  useEffect(() => {
    if (outRef.current) outRef.current.scrollTop = outRef.current.scrollHeight;
  }, [run?.output]);
  // runshore-apps-log-feed: each update of the run goes to the centre Activity feed when onRun is given
  useEffect(() => { if (onRun && run) onRun(run); }, [run]); // eslint-disable-line react-hooks/exhaustive-deps

  const act = async (app, action) => {
    setRun({ appId: app.id, appName: app.name, action, status: "running", output: "", startedAt: new Date() });
    try {
      const r = await fetch(`${API}/${encodeURIComponent(app.id)}/${encodeURIComponent(action)}`, { method: "POST" });
      const body = await r.json().catch(() => ({}));
      if (!r.ok || !body.execution_id) throw new Error(body.error || `HTTP ${r.status}`);
      const id = body.execution_id;
      for (;;) {
        await new Promise((res) => setTimeout(res, 2000));
        if (!alive.current) return;
        const s = await fetch(`${API}/executions/${encodeURIComponent(id)}`).then((x) => x.json()).catch(() => null);
        if (!s) continue;
        const done = s.status && s.status !== "running";
        setRun((prev) => prev && { ...prev, status: s.status || "running", output: s.output || s.error || prev.output });
        if (done) break;
      }
    } catch (e) {
      setRun((prev) => prev && { ...prev, status: "error", output: `[ERROR] ${e.message}` });
    }
    refresh();
  };

  // dbplat-client-apps-copy: copy the run's full output (same idea as Copy Log on Activity)
  const copyOutput = async () => {
    if (!run) return;
    const text = `${run.appName} -- ${ACTION_LABEL[run.action] || run.action} -- ${STATUS_LABEL[run.status] || run.status}\n${run.output || ""}`;
    try {
      await navigator.clipboard.writeText(text);
    } catch {
      const t = document.createElement("textarea"); t.value = text; document.body.appendChild(t); t.select();
      try { document.execCommand("copy"); } finally { document.body.removeChild(t); }
    }
    setCopied(true);
    setTimeout(() => setCopied(false), 1500);
  };

  const busy = run && run.status === "running";
  // dbplat-client-apps-dbcheck: null = unknown (not the Kubernetes scope), else deployed or not
  const local = String(domainScope || "").toLowerCase() === "kubernetes";
  const dbDeployed = (a) =>
    local ? (containerList || []).some((c) => String(c.id || "").toLowerCase() === DB_NS[a.database]) : null;
  const runColor = !run ? C.muted : run.status === "running" ? C.warn : run.status === "success" ? C.ok : C.bad;

  // runshore-apps-runlog: the run's output. Compact (DEMO's Apps panel): shown inside its own app's card,
  // only while that card is expanded -- collapsing the card hides it. Full width: under the cards, as before.
  const runBox = run && (
        <div style={{ border: `1px solid ${C.border}`, borderRadius: 6, background: C.row }}>
      <div style={{ display: "flex", alignItems: "center", flexWrap: "wrap", gap: compact ? 8 : 10, padding: compact ? "6px 10px" : "8px 12px", borderBottom: `1px solid ${C.border}`, fontSize: "13px" }}>
        {!compact && <strong>{run.appName}</strong>}
        <span style={{ color: C.muted }}>{ACTION_LABEL[run.action] || run.action}</span>
        <span style={{ color: runColor, fontWeight: 500, fontSize: "11px" }}>{STATUS_LABEL[run.status] || run.status}</span>
        <span style={{ marginLeft: "auto", color: C.faint, fontSize: "11px" }}>started {run.startedAt.toLocaleTimeString()}</span>
        <button type="button" onClick={copyOutput} disabled={!run.output}
          style={{ fontFamily: SANS, fontSize: "11px", padding: "3px 9px", borderRadius: 4, cursor: run.output ? "pointer" : "default",
                   color: copied ? C.ok : C.text, background: "transparent", border: `1px solid ${C.border}` }}>
          {copied ? "Copied" : "Copy"}
        </button>
      </div>
      {!onRun && (<pre ref={outRef} style={{ margin: 0, padding: "10px 12px", maxHeight: compact ? 200 : 280, overflow: "auto", fontFamily: MONO, fontSize: "11px", lineHeight: 1.45, color: "#D6DBE1", background: C.code, whiteSpace: "pre-wrap" }}>
        {run.output || (run.status === "running" ? "Waiting for output…" : "")}
      </pre>)}
    </div>
  );

  return (
    <div style={{ fontFamily: SANS, color: C.text, display: "flex", flexDirection: "column", gap: 12 }}>
      {!compact && <div style={{ fontSize: "13px", color: C.muted, lineHeight: 1.5 }}>
        Real applications using the RunShore databases on the local Kubernetes scope (minikube). Each has its own
        database and user, and its own workload that stops by itself after 5 minutes. Watch the effect in the
        database's monitoring dashboard (Connect).
      </div>}

      {error && <div style={{ color: C.bad, fontSize: "13px" }}>{error}</div>}
      {!local && (
        <div style={{ color: C.warn, fontSize: "12px" }}>
          These apps run on the local Kubernetes scope. Select SCOPE: Kubernetes to see whether each database is deployed.
        </div>
      )}

      {/* runshore-fit-window: in DEMO's Apps panel the cards stop above the bottom of the window and scroll */}
      <div ref={listRef} style={{ display: "flex", flexDirection: "column", gap: 8, ...(compact ? { maxHeight: listMax, overflowY: "auto", paddingRight: 2 } : {}) }}>
        {apps.map((a) => {
          const mine = busy && run.appId === a.id;
          const wl = a.workload_pid > 0;
          const noDb = dbDeployed(a) === false;
          const shut = compact && !open[a.id] && !mine;
          const summary = noDb ? ["Database not deployed", C.faint] : a.app_up ? [wl ? "App + workload running" : "App running", C.ok] : ["App stopped", C.faint];
          return (
            <div key={a.id} style={{ border: `1px solid ${mine ? "#4B8DCC" : C.border}`, borderRadius: 6, background: C.row, padding: compact ? "8px 10px" : "10px 12px", display: "flex", flexDirection: "column", gap: 8 }}>
              <div onClick={compact ? headerToggle(() => toggle(a.id)) : undefined} style={{ display: "flex", alignItems: "center", gap: compact ? 8 : 10, flexWrap: "wrap", cursor: compact ? "pointer" : "default", minWidth: 0 }}>
                <span title={a.name} style={{ fontWeight: 700, fontSize: compact ? "12px" : "14px", ...(compact ? { flex: "1 1 0", minWidth: 0, overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" } : {}) }}>{a.name}</span>
                <span style={{ display: "inline-flex", alignItems: "center", gap: 6, flex: "0 0 auto", whiteSpace: "nowrap", fontSize: "11px", color: C.text, border: `1px solid ${C.border}`, borderRadius: 4, padding: "2px 7px" }}>
                  <span style={{ width: 9, height: 9, borderRadius: 2, background: DB_COLOR[a.database] || C.faint }} />{a.database}
                </span>
                {compact && <span style={{ flex: "0 0 auto" }}><CollapseButton collapsed={shut} onToggle={() => toggle(a.id)} label={a.name} /></span>}
                {shut && <span style={{ width: "100%", fontSize: "11px", color: summary[1] }}><Dot on={summary[1] === C.ok} />{summary[0]}</span>}
                {!shut && <span style={compact ? { display: "flex", flexWrap: "wrap", gap: "4px 12px", width: "100%", fontSize: "11px", color: C.muted } : { marginLeft: "auto", display: "inline-flex", gap: 14, fontSize: "12px", color: C.muted, whiteSpace: "nowrap" }}>
                  {/* dbplat-client-apps-chips: in the order each depends on the one before */}
                  {dbDeployed(a) !== null && (
                    <span title="Pods in the database's namespace (the same check as the DATABASE panel)"><Dot on={dbDeployed(a)} />Database {dbDeployed(a) ? "deployed" : "not deployed"}</span>
                  )}
                  <span title={`The app's port-forward to its database: 127.0.0.1:${a.db_port}`}><Dot on={a.db_link_up} />Connection {a.db_link_up ? "open" : "closed"}</span>
                  <span title={`The app answers on ${a.url}`}><Dot on={a.app_up} />App {a.app_up ? "running" : "stopped"}</span>
                  <span><Dot on={wl} />Workload {wl ? "running" : "off"}</span>
                </span>}
              </div>
              {noDb && !compact && (
                <div style={{ fontSize: "12px", color: C.warn }}>
                  {a.database} is not deployed. Deploy it in the DATABASE panel first; Start is available once it is running.
                </div>
              )}
              {!shut && <div style={{ display: "flex", alignItems: "center", gap: 6, flexWrap: "wrap" }}>
                <span style={{ fontSize: "11px", color: C.faint, marginRight: 2 }}>App</span>
                <Btn onClick={() => act(a, "start")} disabled={busy || a.app_up || noDb}>Start</Btn>
                <Btn tone="stop" onClick={() => act(a, "stop")} disabled={busy || (!a.app_up && !a.db_link_up && !wl)}>Stop</Btn>
                <Btn onClick={() => window.open(a.url, "_blank", "noopener")} disabled={!a.app_up} title={a.url}>Open</Btn>
                {compact ? <span style={{ flexBasis: "100%", height: 0 }} /> : <span style={{ width: 1, height: 22, background: C.border, margin: "0 6px" }} />}
                <span style={{ fontSize: "11px", color: C.faint, marginRight: 2 }}>Workload</span>
                <Btn onClick={() => act(a, "workload-start")} disabled={busy || !a.app_up || wl || noDb}>Start</Btn>
                <Btn tone="stop" onClick={() => act(a, "workload-stop")} disabled={busy || !wl}>Stop</Btn>
                {!compact && <span style={{ marginLeft: "auto", fontSize: "11px", fontFamily: MONO, color: C.faint }}>{a.url}</span>}
              </div>}
              {compact && !shut && run && run.appId === a.id && runBox}
            </div>
          );
        })}
        {apps.length === 0 && !error && <div style={{ color: C.muted, fontSize: "13px" }}>Loading…</div>}
      </div>

      <div style={{ fontSize: "11px", color: C.faint }}>
        {checkedAt ? `Status checked ${checkedAt.toLocaleTimeString()} (every 5 s)` : ""}
        {!compact && " · Reports: apps/runtime/reports/"}
      </div>

      {!compact && runBox}
    </div>
  );
}
