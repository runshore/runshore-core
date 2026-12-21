// runshore-inhouse-v3a: INHOUSE > Databases, right column: the customer's database servers.
// A server is created first (customer, engine, version, expected data size), sized by its Plan, which checks
// the Inhouse cluster and advises: when it does not fit, move to a cloud scope (ADMIN: Inhouse cluster) or ask
// the customer's engineers to add storage. RunShore never grows storage itself. Dumps are then imported into
// the server (Import). One server per customer, engine and version.
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import CollapsibleSection from "../shared/CollapsibleSection";
import { BACKEND_ORIGIN } from "../../services/hosts";
import { ENGINE_VERSIONS } from "./dumpVersions";

const API = `${BACKEND_ORIGIN}/api/v1/inhouse/servers`;
const WS = "workspace=inhouse";
const btn = { height: "28px", padding: "0 10px", borderRadius: "4px", border: "1px solid #484F5A", background: "#272C36", color: "#E3E7EC", fontSize: "11px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)" };
const btnMain = { ...btn, background: "#246B52", borderColor: "#347D63", color: "#FFFFFF" };
const field = { height: "30px", padding: "0 8px", borderRadius: "4px", border: "1px solid #484F5A", background: "#1B1F27", color: "#E3E7EC", fontSize: "11px", fontFamily: "var(--font-sans)", width: "100%", boxSizing: "border-box" };
const label = { display: "flex", flexDirection: "column", gap: "4px", color: "#A4AAB3", fontSize: "11px" };
const TONE = { ok: ["#12261E", "#56D364", "#1F5133"], warn: ["#2D2410", "#E3B341", "#5C4813"], bad: ["#2D1517", "#F28B82", "#6B2C2F"], info: ["#1F2A3A", "#79B8FF", "#2E4A66"] };
const pill = (tone) => { const [bg, fg, bd] = TONE[tone] || TONE.info; return { display: "inline-block", padding: "2px 8px", borderRadius: "10px", fontSize: "11px", background: bg, color: fg, border: `1px solid ${bd}` }; };
const STATE_TONE = { running: "ok", stopped: "warn", failed: "bad", missing: "bad", creating: "info", starting: "info", stopping: "info", dropping: "info" };
const checkColour = (s) => (s === "PASS" ? "#56D364" : s === "WARN" ? "#E3B341" : "#F28B82");

async function call(url, options = {}, timeoutMs = 20000) {
  const controller = new AbortController();
  const timer = window.setTimeout(() => controller.abort(), timeoutMs);
  try {
    const r = await fetch(url, { headers: { "Content-Type": "application/json" }, ...options, signal: controller.signal });
    let d = {};
    try { d = await r.json(); } catch { d = {}; }
    return { ok: r.ok, status: r.status, data: d };
  } finally {
    window.clearTimeout(timer);
  }
}

function Checks({ lines }) {
  return (lines || []).map((c, i) => (
    <div key={i} style={{ fontFamily: "var(--font-mono, monospace)", fontSize: "11px", lineHeight: 1.6 }}>
      <span style={{ color: checkColour(c.status) }}>{c.status}</span>{"  "}{c.text}
    </div>
  ));
}

export default function InhouseServersPanel({ styles }) {
  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};
  const [servers, setServers] = useState([]);
  const [cluster, setCluster] = useState({ name: "", up: true });
  const [form, setForm] = useState({ customer: "", engine: "mysql", version: "8.0", expectedMB: "" });
  const [plan, setPlan] = useState(null); // { key, plan, error }
  const [busy, setBusy] = useState("");
  const [error, setError] = useState("");
  const [open, setOpen] = useState("");
  const [confirmDrop, setConfirmDrop] = useState("");
  const loadingRef = useRef(false);

  const load = useCallback(() => {
    // setInterval must never stack slow Kubernetes-backed list requests.
    if (loadingRef.current) return undefined;
    loadingRef.current = true;
    return call(`${API}?${WS}`, {}, 12000).then(({ ok, data }) => {
      if (ok) {
        const nextServers = Array.isArray(data.servers) ? data.servers : [];
        setServers(nextServers);
        setCluster({ name: data.cluster || "", up: data.clusterAnswering !== false });

        // Clear only the stale create/start message after this exact server is confirmed running.
        const customer = form.customer.trim().toLowerCase();
        const matchingServerRunning = nextServers.some((server) =>
          String(server.customer || "").trim().toLowerCase() === customer &&
          String(server.engine || "").toLowerCase() === form.engine &&
          String(server.version || "") === String(form.version) &&
          server.state === "running"
        );
        if (customer && matchingServerRunning) {
          setError((current) => /starting now|wait for it to finish/i.test(current) ? "" : current);
        }
      }
    }).catch(() => { /* keep the last known list; the next poll will retry */ })
      .finally(() => { loadingRef.current = false; });
  }, [form.customer, form.engine, form.version]);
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
    try {
      const { ok, data } = await call(`${API}?${WS}&plan=1`, { method: "POST", body: body() }, 45000);
      if (!ok) setError(data.error || "The plan could not be made.");
      else setPlan({ key, plan: data.plan, id: data.id });
    } catch (e) { setError(e instanceof Error ? e.message : String(e)); }
    finally { setBusy(""); }
  };
  const doCreate = async () => {
    setBusy("create"); setError("");
    try {
      const { ok, data } = await call(`${API}?${WS}`, { method: "POST", body: body() });
      if (!ok) { setError(data.error || "The server was not created."); if (data.plan) setPlan({ key, plan: data.plan }); }
      else { setOpen(data.server?.id || ""); setPlan(null); setForm((f) => ({ ...f, expectedMB: "" })); }
    } catch (e) { setError(e instanceof Error ? e.message : String(e)); }
    finally { setBusy(""); load(); }
  };
  const act = async (id, action) => {
    setConfirmDrop(""); setError(""); setBusy(`${id}:${action}`);
    try {
      const { ok, data } = await call(`${API}/${encodeURIComponent(id)}${action === "drop" ? "" : `/${action}`}?${WS}`, { method: action === "drop" ? "DELETE" : "POST" });
      if (!ok) setError(data.error || `${action} failed.`);
    } catch (e) { setError(e instanceof Error ? e.message : String(e)); }
    finally { setBusy(""); load(); }
  };

  const planFresh = plan && plan.key === key;
  const canCreate = planFresh && plan.plan?.fits && !busy;
  const working = (s) => ["creating", "starting", "stopping", "dropping"].includes(s.state);

  return (
    <CollapsibleSection id="inhouse.servers" style={{ ...panel, flex: "0 0 auto", maxHeight: "60%", overflowY: "auto" }}>
      <div style={{ ...header, position: "sticky", top: 0, zIndex: 1 }}>
        <h3 style={title}>Database servers</h3>
        <span style={{ color: "#A4AAB3", fontSize: "11px" }}>One per customer, engine and version{cluster.name ? ` · on ${cluster.name}` : ""}</span>
      </div>
      {!cluster.up && <div style={{ padding: "8px 12px", color: "#E3B341", fontSize: "11px" }}>The Inhouse cluster {cluster.name} is not answering: states are as last recorded.</div>}
      <div style={{ padding: "8px 12px", display: "grid", gap: "6px", fontSize: "11px" }}>
        {servers.length === 0 && <div style={{ color: "#A4AAB3" }}>No servers yet. Plan one below, then create it; dumps are then imported into it.</div>}
        {servers.map((s) => (
          <div key={s.id} style={{ border: "1px solid #313742", borderRadius: "6px", padding: "6px 8px" }}>
            <div style={{ display: "flex", alignItems: "center", gap: "8px", flexWrap: "wrap" }}>
              <span style={{ fontWeight: 500, color: "#E3E7EC" }}>{s.id}</span>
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
      <div style={{ padding: "10px 12px", borderTop: "1px solid #313742", display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(120px, 1fr))", gap: "10px" }}>
        <label style={label}>Customer<input style={field} value={form.customer} onChange={set("customer")} placeholder="for example acme" /></label>
        <label style={label}>Engine
          <select style={field} value={form.engine} onChange={set("engine")}>
            {Object.entries(ENGINE_VERSIONS).map(([id, e]) => <option key={id} value={id}>{e.label}</option>)}
          </select>
        </label>
        <label style={label}>Version
          <select style={field} value={form.version} onChange={set("version")}>
            {versions.map((v) => <option key={v} value={v}>{v}</option>)}
          </select>
        </label>
        <label style={label} title="The customer's database size, from the dump's manifest">Expected data (MB)<input style={field} value={form.expectedMB} onChange={set("expectedMB")} inputMode="numeric" placeholder="for example 700" /></label>
      </div>
      {planFresh && (
        <div style={{ padding: "0 12px 8px" }}>
          <div style={{ marginBottom: "4px" }}><span style={pill(plan.plan?.fits ? "ok" : "bad")}>{plan.plan?.advice}</span></div>
          <Checks lines={plan.plan?.checks} />
        </div>
      )}
      <div style={{ padding: "0 12px 12px", display: "flex", alignItems: "center", gap: "8px", flexWrap: "wrap" }}>
        <span style={{ color: error ? "#F28B82" : "#A4AAB3", fontSize: "11px", flex: 1 }}>{error || "Plan first: it sizes the server and checks the cluster has room. RunShore only advises; it never adds storage."}</span>
        <button type="button" style={busy === "plan" ? { ...btn, opacity: 0.7 } : btn} disabled={Boolean(busy) || !form.customer || !form.expectedMB} onClick={doPlan}>{busy === "plan" ? "Planning…" : "Plan"}</button>
        <button type="button" style={canCreate ? btnMain : { ...btnMain, opacity: 0.5, cursor: "not-allowed" }} disabled={!canCreate} title={canCreate ? "Creates the server as planned" : "Plan first; Create is offered when the plan fits"} onClick={doCreate}>{busy === "create" ? "Creating…" : "Create server"}</button>
      </div>
    </CollapsibleSection>
  );
}
