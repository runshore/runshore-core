// runshore-inhouse-v3a: INHOUSE > Databases, right column: the customer's database servers.
// A server is created first (customer, engine, version, expected data size), sized by its Plan, which checks
// the Inhouse cluster and advises: when it does not fit, move to a cloud scope (ADMIN: Inhouse cluster) or ask
// the customer's engineers to add storage. RunShore never grows storage itself. Dumps are then imported into
// the server (Import). One server per customer, engine and version.
// runshore-inhouse-v3a1: every action (Plan, Create, Stop, Start, Drop) is reported to the Activity Discovery
// feed like the other panels: "running" at once, then the checks and the adapter's full log when it settles.
// Sizes match the middle panel (10-11px text, compact buttons).
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import CollapsibleSection from "../shared/CollapsibleSection";
import { BACKEND_ORIGIN } from "../../services/hosts";
import { ENGINE_VERSIONS } from "./dumpVersions";

const API = `${BACKEND_ORIGIN}/api/v1/inhouse/servers`;
const WS = "workspace=inhouse";
const btn = { height: "24px", padding: "0 8px", borderRadius: "4px", border: "1px solid #484F5A", background: "#272C36", color: "#E3E7EC", fontSize: "10px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)" };
const btnMain = { ...btn, background: "#246B52", borderColor: "#347D63", color: "#FFFFFF" };
const field = { height: "26px", padding: "0 6px", borderRadius: "4px", border: "1px solid #484F5A", background: "#1B1F27", color: "#E3E7EC", fontSize: "11px", fontFamily: "var(--font-sans)", width: "100%", boxSizing: "border-box" };
const label = { display: "flex", flexDirection: "column", gap: "4px", color: "#A4AAB3", fontSize: "10px" };
const TONE = { ok: ["#12261E", "#56D364", "#1F5133"], warn: ["#2D2410", "#E3B341", "#5C4813"], bad: ["#2D1517", "#F28B82", "#6B2C2F"], info: ["#1F2A3A", "#79B8FF", "#2E4A66"] };
const pill = (tone) => { const [bg, fg, bd] = TONE[tone] || TONE.info; return { display: "inline-block", padding: "1px 7px", borderRadius: "10px", fontSize: "10px", background: bg, color: fg, border: `1px solid ${bd}` }; };
const STATE_TONE = { running: "ok", stopped: "warn", failed: "bad", missing: "bad", creating: "info", starting: "info", stopping: "info", dropping: "info" };
const checkColour = (s) => (s === "PASS" ? "#56D364" : s === "WARN" ? "#E3B341" : "#F28B82");

async function call(url, options = {}) {
  const r = await fetch(url, { headers: { "Content-Type": "application/json" }, ...options });
  let d = {};
  try { d = await r.json(); } catch { d = {}; }
  return { ok: r.ok, status: r.status, data: d };
}

function Checks({ lines }) {
  return (lines || []).map((c, i) => (
    <div key={i} style={{ fontFamily: "var(--font-mono, monospace)", fontSize: "10px", lineHeight: 1.5 }}>
      <span style={{ color: checkColour(c.status) }}>{c.status}</span>{"  "}{c.text}
    </div>
  ));
}

const ACTION_TITLE = { create: "Create server", stop: "Stop server", start: "Start server", drop: "Drop server" };
const ACTION_DONE = { create: "running", start: "running", stop: "stopped", drop: "" }; // "" = gone

export default function InhouseServersPanel({ styles, onResult = null }) {
  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};
  const input = styles?.formSelect ? { ...styles.formSelect, height: "26px", padding: "0 8px" } : field; // as Add database
  const [servers, setServers] = useState([]);
  const [cluster, setCluster] = useState({ name: "", up: true });
  const [form, setForm] = useState({ customer: "", engine: "mysql", version: "8.0", expectedMB: "" });
  const [plan, setPlan] = useState(null); // { key, plan, error }
  const [busy, setBusy] = useState("");
  const [error, setError] = useState("");
  const [open, setOpen] = useState("");
  const [confirmDrop, setConfirmDrop] = useState("");
  const pending = useRef({}); // id -> { action, title }: reported to the feed when the server settles

  // The Activity feed (as every other panel): running now, then the result.
  const feed = useCallback((r) => { if (onResult) onResult(r); }, [onResult]);
  const settle = useCallback(async (list) => {
    for (const [id, p] of Object.entries(pending.current)) {
      const s = list.find((x) => x.id === id);
      if (s && ["creating", "starting", "stopping", "dropping"].includes(s.state)) continue;
      delete pending.current[id];
      let log = "";
      try { const { ok, data } = await call(`${API}/${encodeURIComponent(id)}/log?${WS}`); if (ok) log = data.log || ""; } catch { /* no log */ }
      const ok = s ? s.state === ACTION_DONE[p.action] : ACTION_DONE[p.action] === "";
      feed({ ok, title: p.title, lines: s ? s.checks || [] : [], message: [s?.message, log && `--- server log ---\n${log.trimEnd()}`].filter(Boolean).join("\n\n") });
    }
  }, [feed]);

  const load = useCallback(async () => {
    try {
      const { ok, data } = await call(`${API}?${WS}`);
      if (ok) {
        const list = Array.isArray(data.servers) ? data.servers : [];
        setServers(list); setCluster({ name: data.cluster || "", up: data.clusterAnswering !== false });
        if (Object.keys(pending.current).length) settle(list);
      }
    } catch { /* backend not answering: keep the list */ }
  }, [settle]);
  useEffect(() => { load(); const t = setInterval(load, 3000); return () => clearInterval(t); }, [load]);

  const versions = ENGINE_VERSIONS[form.engine]?.versions || [];
  const key = useMemo(() => JSON.stringify(form), [form]);
  const body = () => JSON.stringify({ customer: form.customer.trim().toLowerCase(), engine: form.engine, version: form.version, expectedMB: Number(form.expectedMB) || 0 });
  const set = (k) => (e) => {
    const v = e.target.value;
    setForm((f) => (k === "engine" ? { ...f, engine: v, version: (ENGINE_VERSIONS[v]?.versions || []).slice(-1)[0] || "" } : { ...f, [k]: v }));
    setError("");
  };

  const doPlan = async () => {
    setBusy("plan"); setError(""); setPlan(null);
    const title = `Plan server · ${form.customer.trim().toLowerCase()} ${form.engine} ${form.version} · ${form.expectedMB} MB`;
    feed({ running: true, title, lines: [], message: "" });
    try {
      const { ok, data } = await call(`${API}?${WS}&plan=1`, { method: "POST", body: body() });
      if (!ok) { setError(data.error || "The plan could not be made."); feed({ ok: false, title, lines: [], message: data.error || "The plan could not be made." }); }
      else { setPlan({ key, plan: data.plan, id: data.id }); feed({ ok: Boolean(data.plan?.fits), title, lines: data.plan?.checks || [], message: data.plan?.advice || "" }); }
    } catch (e) { const m = e instanceof Error ? e.message : String(e); setError(m); feed({ ok: false, title, lines: [], message: m }); }
    finally { setBusy(""); }
  };
  const doCreate = async () => {
    setBusy("create"); setError("");
    const title = `${ACTION_TITLE.create} · ${form.customer.trim().toLowerCase()} ${form.engine} ${form.version}`;
    feed({ running: true, title, lines: [], message: "" });
    try {
      const { ok, data } = await call(`${API}?${WS}`, { method: "POST", body: body() });
      if (!ok) { setError(data.error || "The server was not created."); if (data.plan) setPlan({ key, plan: data.plan }); feed({ ok: false, title, lines: data.plan?.checks || [], message: data.error || "The server was not created." }); }
      else { const id = data.server?.id || ""; if (id) pending.current[id] = { action: "create", title: `${title} · ${id}` }; setOpen(id); setPlan(null); setForm((f) => ({ ...f, expectedMB: "" })); }
    } catch (e) { const m = e instanceof Error ? e.message : String(e); setError(m); feed({ ok: false, title, lines: [], message: m }); }
    finally { setBusy(""); load(); }
  };
  const act = async (id, action) => {
    setConfirmDrop(""); setError(""); setBusy(`${id}:${action}`);
    const title = `${ACTION_TITLE[action]} · ${id}`;
    feed({ running: true, title, lines: [], message: "" });
    try {
      const { ok, data } = await call(`${API}/${encodeURIComponent(id)}${action === "drop" ? "" : `/${action}`}?${WS}`, { method: action === "drop" ? "DELETE" : "POST" });
      if (!ok) { setError(data.error || `${action} failed.`); feed({ ok: false, title, lines: data.checks || data.plan?.checks || [], message: data.error || `${action} failed.` }); }
      else pending.current[id] = { action, title };
    } catch (e) { const m = e instanceof Error ? e.message : String(e); setError(m); feed({ ok: false, title, lines: [], message: m }); }
    finally { setBusy(""); load(); }
  };

  const planFresh = plan && plan.key === key;
  const canCreate = planFresh && plan.plan?.fits && !busy;
  const working = (s) => ["creating", "starting", "stopping", "dropping"].includes(s.state);

  return (
    <CollapsibleSection id="inhouse.servers" style={{ ...panel, flex: "0 0 auto", maxHeight: "60%", overflowY: "auto" }}>
      <div style={{ ...header, position: "sticky", top: 0, zIndex: 1 }}>
        <h3 style={title}>Database servers</h3>
        <span style={{ color: "#A4AAB3", fontSize: "10px" }}>One per customer, engine and version{cluster.name ? ` · on ${cluster.name}` : ""}</span>
      </div>
      {!cluster.up && <div style={{ padding: "8px 12px", color: "#E3B341", fontSize: "10px" }}>The Inhouse cluster {cluster.name} is not answering: states are as last recorded.</div>}
      <div style={{ padding: "8px 12px", display: "grid", gap: "6px", fontSize: "10px", lineHeight: 1.5 }}>
        {servers.length === 0 && <div style={{ color: "#A4AAB3" }}>No servers yet. Plan one below, then create it; dumps are then imported into it.</div>}
        {servers.map((s) => (
          <div key={s.id} style={{ border: "1px solid #313742", borderRadius: "6px", padding: "6px 8px" }}>
            <div style={{ display: "flex", alignItems: "center", gap: "8px", flexWrap: "wrap" }}>
              <span style={{ fontWeight: 600, color: "#E3E7EC", fontSize: "11px" }}>{s.id}</span>
              <span style={{ color: "#A4AAB3" }}>{(ENGINE_VERSIONS[s.engine] || {}).label || s.engine} {s.version} · {s.volumeGiB} GiB</span>
              <span style={pill(STATE_TONE[s.state])} title={s.message || ""}>{s.state}</span>
              <span style={{ flex: 1 }} />
              {confirmDrop === s.id ? (<>
                <button type="button" style={{ ...btn, borderColor: "#6B2C2F", color: "#F28B82" }} onClick={() => act(s.id, "drop")}>Yes, drop</button>
                <button type="button" style={btn} onClick={() => setConfirmDrop("")}>Cancel</button>
              </>) : (<>
                {s.state === "running" && <button type="button" style={btn} disabled={Boolean(busy)} title="Stops the server; its data is kept" onClick={() => act(s.id, "stop")}>Stop</button>}
                {s.state === "stopped" && <button type="button" style={btn} disabled={Boolean(busy)} title="Starts it again if the cluster has room" onClick={() => act(s.id, "start")}>Start</button>}
                {!working(s) && <button type="button" style={btn} disabled={Boolean(busy)} title="Removes the server, its storage and data" onClick={() => setConfirmDrop(s.id)}>Drop…</button>}
              </>)}
              <button type="button" style={btn} onClick={() => setOpen(open === s.id ? "" : s.id)}>{open === s.id ? "Hide" : "Details"}</button>
            </div>
            {s.message && <div style={{ color: s.state === "failed" ? "#F28B82" : "#A4AAB3", marginTop: "4px" }}>{s.message}</div>}
            {open === s.id && (
              <div style={{ marginTop: "6px", borderTop: "1px solid #313742", paddingTop: "6px" }}>
                {s.advice && <div style={{ color: "#C9CED5", marginBottom: "4px" }}>Plan: {s.advice}</div>}
                <Checks lines={s.plan} />
                {(s.checks || []).length > 0 && <div style={{ color: "#A4AAB3", margin: "4px 0 2px" }}>Last action</div>}
                <Checks lines={s.checks} />
              </div>
            )}
          </div>
        ))}
      </div>
      <div style={{ padding: "10px 12px", borderTop: "1px solid #313742", display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(110px, 1fr))", gap: "8px" }}>
        <label style={label}>Customer<input style={input} value={form.customer} onChange={set("customer")} placeholder="for example acme" /></label>
        <label style={label}>Engine
          <select style={input} value={form.engine} onChange={set("engine")}>
            {Object.entries(ENGINE_VERSIONS).map(([id, e]) => <option key={id} value={id}>{e.label}</option>)}
          </select>
        </label>
        <label style={label}>Version
          <select style={input} value={form.version} onChange={set("version")}>
            {versions.map((v) => <option key={v} value={v}>{v}</option>)}
          </select>
        </label>
        <label style={label} title="The customer's database size, from the dump's manifest">Expected data (MB)<input style={input} value={form.expectedMB} onChange={set("expectedMB")} inputMode="numeric" placeholder="for example 700" /></label>
      </div>
      {planFresh && (
        <div style={{ padding: "0 12px 8px" }}>
          <div style={{ marginBottom: "4px" }}><span style={pill(plan.plan?.fits ? "ok" : "bad")}>{plan.plan?.advice}</span></div>
          <Checks lines={plan.plan?.checks} />
        </div>
      )}
      <div style={{ padding: "0 12px 12px", display: "flex", alignItems: "center", gap: "8px", flexWrap: "wrap" }}>
        <span style={{ color: error ? "#F28B82" : "#A4AAB3", fontSize: "10px", flex: 1 }}>{error || "Plan first: it sizes the server and checks the cluster has room. RunShore only advises; it never adds storage."}</span>
        <button type="button" style={busy === "plan" ? { ...btn, opacity: 0.7 } : btn} disabled={Boolean(busy) || !form.customer || !form.expectedMB} onClick={doPlan}>{busy === "plan" ? "Planning…" : "Plan"}</button>
        <button type="button" style={canCreate ? btnMain : { ...btnMain, opacity: 0.5, cursor: "not-allowed" }} disabled={!canCreate} title={canCreate ? "Creates the server as planned" : "Plan first; Create is offered when the plan fits"} onClick={doCreate}>{busy === "create" ? "Creating…" : "Create server"}</button>
      </div>
    </CollapsibleSection>
  );
}
