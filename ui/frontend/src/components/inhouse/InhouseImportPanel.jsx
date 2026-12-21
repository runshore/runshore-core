// runshore-workspace-remap-v1: Inhouse > Customer dump import.
// Inhouse takes a database dump supplied by the customer and restores it into a
// RunShore-owned database. The customer's version may differ from what RunShore runs,
// so the operator chooses the target engine version; a newer target means the restore
// also upgrades. Downgrades are refused. MySQL restores target an existing Inhouse server.
//
// This screen reads only the first 64 KB of the chosen file in the browser to detect
// the engine and source version. The dump is uploaded only when the operator selects Restore.
import CollapsibleSection from "../shared/CollapsibleSection"; // runshore-collapse-panels
import { TWO_COLUMNS } from "../shared/layout";
import { useEffect, useMemo, useState, useCallback } from "react";
import { BACKEND_ORIGIN } from "../../services/hosts";
import { dbContext } from "../observe/dbContext";
import { SIDE_WIDTH } from "../shared/layout";
import { DEPTH_CSS } from "../shared/workspaceDepth"; // runshore-depth
import { ENGINE_VERSIONS, compareVersions, detectDump, nearestSupported } from "./dumpVersions";

const STEPS = [
  { id: "upload", label: "Dump file", desc: "Choose the customer's dump" },
  { id: "version", label: "Versions", desc: "Source detected, target chosen" },
  { id: "restore", label: "Restore", desc: "Into a RunShore database" },
  { id: "upgrade", label: "Upgrade check", desc: "When target is newer" },
  { id: "compare", label: "Compare", desc: "Copy vs customer database (AI)" },
];

const STAGE_TONE = { waiting: "", running: "info", ok: "ok", failed: "bad" }; // runshore-inhouse-import
const ACCENT = { bg: "#1F2A3A", border: "#2E4A66", fg: "#79B8FF" };
const btn = { height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A", background: "#272C36", color: "#E3E7EC", fontSize: "11px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)" };
const btnMain = { ...btn, background: "#246B52", borderColor: "#347D63", color: "#FFFFFF" };
const field = { height: "30px", padding: "0 8px", borderRadius: "4px", border: "1px solid #484F5A", background: "#1B1F27", color: "#E3E7EC", fontSize: "11px", fontFamily: "var(--font-sans)" };
const label = { display: "block", color: "#A4AAB3", fontSize: "11px", marginBottom: "4px", letterSpacing: "0.04em" };

function pill(tone) {
  const t = {
    ok: { background: "#12261E", color: "#56D364", border: "#1F5133" },
    warn: { background: "#2D2410", color: "#E3B341", border: "#5C4813" },
    bad: { background: "#2D1517", color: "#F28B82", border: "#6B2C2F" },
    info: { background: "#1F2A3A", color: "#79B8FF", border: "#2E4A66" },
  }[tone] || { background: "#22252F", color: "#A4AAB3", border: "#313742" };
  return { display: "inline-block", padding: "2px 8px", borderRadius: "10px", fontSize: "11px", background: t.background, color: t.color, border: `1px solid ${t.border}` };
}

export default function InhouseImportPanel({ styles, embedded = false }) {
  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};

  const [file, setFile] = useState(null);
  const [detected, setDetected] = useState(null);
  const [engine, setEngine] = useState("mysql");
  const [source, setSource] = useState("");
  const [servers, setServers] = useState([]);
  const [chosenServerId, setServerId] = useState("");
  const [target, setTarget] = useState("");
  const [name, setName] = useState("");
  // runshore-inhouse-import: the import jobs (one per database, grouped by application)
  const [customer, setCustomer] = useState("");
  const [application, setApplication] = useState("");
  const [jobs, setJobs] = useState([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [openJob, setOpenJob] = useState("");
  const [detail, setDetail] = useState(null);
  const [confirmDrop, setConfirmDrop] = useState("");
  const [copied, setCopied] = useState(false);
  const IMP = `${BACKEND_ORIGIN}/api/v1/inhouse/imports`;
  const WS = "workspace=inhouse"; // runshore-inhouse-import-v2: every call names its workspace
  const [acting, setActing] = useState("");
  const loadServers = useCallback(() => fetch(`${BACKEND_ORIGIN}/api/v1/inhouse/servers?${WS}`)
    .then((r) => r.json())
    .then((d) => setServers(Array.isArray(d.servers) ? d.servers : []))
    .catch(() => { /* keep the last server inventory */ }), [WS]);
  const loadJobs = useCallback(() => fetch(`${IMP}?${WS}`)
    .then((r) => r.json())
    .then((d) => setJobs(Array.isArray(d.imports) ? d.imports : []))
    .catch(() => { /* backend not answering: keep the list */ }), [IMP]);
  useEffect(() => { loadJobs(); const t = setInterval(loadJobs, 3000); return () => clearInterval(t); }, [loadJobs]);
  useEffect(() => { loadServers(); const t = setInterval(loadServers, 5000); return () => clearInterval(t); }, [loadServers]);
  useEffect(() => {
    if (!openJob) return undefined;
    let gone = false;
    const get = () => fetch(`${IMP}/${openJob}?${WS}`).then((r) => r.json()).then((d) => { if (!gone) setDetail(d); }).catch(() => {});
    get(); const t = setInterval(get, 3000);
    return () => { gone = true; clearInterval(t); };
  }, [openJob, IMP]);
  // runshore-registration-v1: the customer database this dump came from, so the restored copy
  // can be compared with it (observability metrics, reported by Ask AI).
  const [customerDbs, setCustomerDbs] = useState([]);
  const [sourceDb, setSourceDb] = useState("");
  useEffect(() => {
    let gone = false;
    fetch(`${BACKEND_ORIGIN}/api/v1/observe/customer-databases?workspace=customer`) // the customer databases, for comparison (read only)
      .then((r) => (r.ok ? r.json() : { databases: [] }))
      .then((d) => { if (!gone) setCustomerDbs((Array.isArray(d.databases) ? d.databases : []).filter((db) => dbContext(db) === "LIVE")); })
      .catch(() => { if (!gone) setCustomerDbs([]); });
    return () => { gone = true; };
  }, []);

  const versions = ENGINE_VERSIONS[engine]?.versions || [];
  const matchingServers = servers.filter((s) => s.state === "running" && s.engine === engine && s.customer === customer && s.version === target);
  // the shared server in use: the user's choice while it still matches, else the only match, else none (derived, not corrected in an effect)
  const serverId = engine !== "mysql" ? ""
    : chosenServerId && matchingServers.some((s) => s.id === chosenServerId) ? chosenServerId
    : matchingServers.length === 1 ? matchingServers[0].id : "";

  const onFile = async (event) => {
    const f = event.target.files && event.target.files[0];
    setFile(f || null);
    setDetected(null);
    if (!f) return;
    const bytes = new Uint8Array(await f.slice(0, 65536).arrayBuffer());
    const d = detectDump(bytes);
    setDetected(d);
    if (d.engine) setEngine(d.engine);
    const eng = d.engine || engine;
    const src = d.version ? nearestSupported(eng, d.version) : "";
    setSource(src);
    setTarget(src || "");
    if (!name) setName(f.name.replace(/\.(sql|dump|archive|dmp|gz)+$/gi, "").replace(/[^a-z0-9-]+/gi, "-").toLowerCase().slice(0, 40));
  };

  const plan = useMemo(() => {
    if (!source || !target) return { tone: "info", text: "Choose the source and target versions." };
    const c = compareVersions(target, source);
    if (c < 0) return { tone: "bad", text: `Downgrade ${source} → ${target} is not supported. Choose ${source} or newer.` };
    if (c > 0) return { tone: "warn", text: `Upgrade ${source} → ${target}. RunShore restores into ${ENGINE_VERSIONS[engine].label} ${target} and runs the engine's upgrade checks.` };
    return { tone: "ok", text: `Same version (${target}). Straight restore, no upgrade.` };
  }, [engine, source, target]);

  const needsSharedServer = engine === "mysql";
  const canStart = Boolean(file && customer && application && name && source && target && plan.tone !== "bad" && !busy && (!needsSharedServer || matchingServers.some((s) => s.id === serverId)));
  const start = async () => {
    setBusy(true); setError("");
    const fd = new FormData();
    fd.append("file", file);
    Object.entries({ customer, application, name, engine, source, target, ...(needsSharedServer ? { serverId } : {}) }).forEach(([k, v]) => fd.append(k, v));
    try {
      const r = await fetch(`${IMP}?${WS}`, { method: "POST", body: fd });
      const d = await r.json();
      if (!r.ok) setError(d.error || `HTTP ${r.status}`);
      else { setOpenJob(d.import.id); setFile(null); setDetected(null); setName(""); setSourceDb(""); }
    } catch (e) { setError(e instanceof Error ? e.message : String(e)); }
    finally { setBusy(false); loadJobs(); }
  };
  const drop = async (id) => {
    setConfirmDrop(""); setError("");
    try { const r = await fetch(`${IMP}/${id}?${WS}`, { method: "DELETE" }); const d = await r.json(); if (!r.ok) setError(d.error || `HTTP ${r.status}`); else if (openJob === id) setOpenJob(""); }
    catch (e) { setError(e instanceof Error ? e.message : String(e)); }
    finally { loadJobs(); }
  };

  // runshore-inhouse-import-v2: stop (data kept) or start a finished import's copy
  const act = async (id, action) => {
    setActing(`${id}:${action}`); setError("");
    try { const r = await fetch(`${IMP}/${id}/${action}?${WS}`, { method: "POST" }); const d = await r.json(); if (!r.ok) setError(d.error || `HTTP ${r.status}`); }
    catch (e) { setError(e instanceof Error ? e.message : String(e)); }
    finally { setActing(""); loadJobs(); }
  };

  const stepState = {
    upload: file ? "done" : "todo",
    version: file && source && target && plan.tone !== "bad" ? "done" : "todo",
    restore: "pending",
    upgrade: plan.tone === "warn" ? "pending" : source && target && plan.tone === "ok" ? "skip" : "todo",
    compare: sourceDb ? "pending" : "todo",
  };

  return (
    <div style={embedded ? { display: "contents" } : { display: "flex", gap: "24px", alignItems: "stretch", width: "100%", padding: "0 11px", boxSizing: "border-box", minWidth: 0 }}>
      {/* runshore-inhouse-ui: embedded in the INHOUSE workspace frame, whose menu replaces this step list */}
      {!embedded && <nav aria-label="Inhouse menu" style={{ flex: `0 0 ${SIDE_WIDTH}px`, width: `${SIDE_WIDTH}px`, minWidth: `${SIDE_WIDTH}px`, maxWidth: `${SIDE_WIDTH}px`, display: "flex", flexDirection: "column", gap: "6px" }}>
        {/* runshore-menu-no-label: the colour shows the workspace; the first step lines up with the first panel. */}
        {STEPS.map((s, i) => {
          const st = stepState[s.id];
          return (
            <div key={s.id} style={{ padding: "9px 12px", borderRadius: "6px", border: `1px solid ${st === "done" ? ACCENT.border : "#313742"}`, background: st === "done" ? ACCENT.bg : "#22252F", fontSize: "11px" }}>
              <div style={{ fontWeight: 500, fontSize: "12px", color: st === "done" ? ACCENT.fg : "#E3E7EC" }}>
                {i + 1} · {s.label} {st === "done" ? "✓" : ""}
              </div>
              <div style={{ color: "#A4AAB3", marginTop: "2px" }}>{st === "skip" ? "Not needed" : s.desc}</div>
            </div>
          );
        })}
        <div style={{ marginTop: "8px", padding: "8px 10px", border: "1px solid #313742", borderRadius: "6px", color: "#A4AAB3", fontSize: "11px", lineHeight: 1.6 }}>
          Customer-supplied dumps are restored into RunShore-owned databases. The customer's own database is never touched.
        </div>
      </nav>}

      {/* runshore-depth: the columns end level with the bottom of the menu (same template as Customer and DEMO) */}
      <style>{DEPTH_CSS}</style>
      <style>{`
        .inhouse-import-scroll { scrollbar-width: thin; scrollbar-color: #64748B #1B1F27; }
        .inhouse-import-scroll::-webkit-scrollbar { width: 9px; }
        .inhouse-import-scroll::-webkit-scrollbar-track { background: #1B1F27; border-radius: 8px; }
        .inhouse-import-scroll::-webkit-scrollbar-thumb { background: #596579; border: 2px solid #1B1F27; border-radius: 8px; }
      `}</style>
      <div className={embedded ? undefined : "rs-depth-area"} style={embedded ? { display: "contents" } : undefined}><div className={embedded ? undefined : "rs-depth-fill"} style={embedded ? { display: "contents" } : undefined}>
      {/* runshore-two-columns: Imported databases | right column: Dump import. */}
      <div className="rs-cols" style={{ flex: "1 1 0", minWidth: 0, display: "grid", gridTemplateColumns: TWO_COLUMNS, gap: "16px", alignItems: "start" }}>

        <CollapsibleSection id="inhouse.imported" style={{ ...panel, gridColumn: 1, gridRow: 1 }}>
          <div style={header}>
            <h3 style={title}>Imported databases</h3>
            <span style={{ color: "#A4AAB3", fontSize: "11px" }}>Restored customer dumps, with source and target version</span>
          </div>
          {jobs.length === 0 ? (
            <div style={{ padding: "14px 12px", color: "#A4AAB3", fontSize: "11px" }}>No imports yet. Choose a dump on the right, then Restore.</div>
          ) : (
            <div style={{ padding: "8px 12px", display: "grid", gap: "10px", fontSize: "11px" }}>
              {Object.entries(jobs.reduce((g, j) => { (g[j.application] = g[j.application] || []).push(j); return g; }, {})).map(([app, list]) => (
                <div key={app}>
                  <div style={{ color: "#A4AAB3", margin: "4px 0 6px" }}>Application · <span style={{ color: "#E3E7EC" }}>{app}</span> · {list.length} {list.length === 1 ? "database" : "databases"}</div>
                  {list.map((j) => (
                    <div key={j.id} style={{ border: "1px solid #313742", borderRadius: "6px", padding: "8px 10px", marginBottom: "6px", background: openJob === j.id ? "#1B2433" : "transparent" }}>
                      <div style={{ display: "flex", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
                        <span style={{ fontWeight: 500, color: "#E3E7EC" }}>{j.name}</span>
                        <span style={{ color: "#A4AAB3" }}>{(ENGINE_VERSIONS[j.engine] || {}).label || j.engine} {j.source} → {j.target} · {j.customer} · {j.file}</span>
                        <span style={{ display: "inline-flex", gap: "4px" }}>{(j.stages || []).map((s) => <span key={s.name} style={pill(STAGE_TONE[s.status])}>{s.name}</span>)}</span>
                        {j.status === "done" && <span style={pill(j.state === "stopped" || j.state === "missing" ? "warn" : "ok")} title={j.serverId ? `Shared server ${j.serverId} is ${j.state}; this database and its data remain on the server` : j.state === "stopped" ? "Stopped: its data is kept" : `Running since ${j.started || "?"}`}>{j.serverId ? `server ${j.state}` : j.state === "stopped" ? "stopped" : "running"}</span>}
                        {j.context && <span style={{ color: "#A4AAB3" }} title={j.serverId ? `Shared database server ${j.serverId}` : "The cluster this copy lives on (ADMIN: Inhouse cluster)"}>{j.serverId ? `on server ${j.serverId}` : `on ${j.context}${j.scope && j.scope !== "kubernetes" ? ` (${j.scope})` : ""}`}</span>}
                        <span style={{ flex: 1 }} />
                        {j.serverId ? <span style={{ color: "#A4AAB3" }}>Lifecycle: Database servers</span> : j.status === "done" && (j.state === "stopped"
                          ? <button type="button" style={btn} disabled={Boolean(acting)} title="Starts the copy again if the cluster has room (ADMIN limits)" onClick={() => act(j.id, "start")}>{acting === `${j.id}:start` ? "Starting…" : "Start"}</button>
                          : <button type="button" style={btn} disabled={Boolean(acting)} title="Stops the copy; its data is kept" onClick={() => act(j.id, "stop")}>{acting === `${j.id}:stop` ? "Stopping…" : "Stop"}</button>)}
                        <button type="button" style={btn} onClick={() => { setOpenJob(openJob === j.id ? "" : j.id); if (openJob === j.id) setDetail(null); }}>{openJob === j.id ? "Hide" : "Details"}</button>
                        {j.status !== "running" && j.status !== "queued" && (confirmDrop === j.id ? (<>
                          <button type="button" style={{ ...btn, borderColor: "#6B2C2F", color: "#F28B82" }} onClick={() => drop(j.id)}>Yes, drop</button>
                          <button type="button" style={btn} onClick={() => setConfirmDrop("")}>Cancel</button>
                        </>) : <button type="button" style={btn} title={j.serverId ? "Removes only this database and its credentials; the shared server, its other databases and storage remain." : "Removes its instance, storage and record"} onClick={() => setConfirmDrop(j.id)}>Drop</button>)}
                      </div>
                      {j.message && <div style={{ color: j.status === "failed" ? "#F28B82" : j.status === "done" ? "#56D364" : "#A4AAB3", marginTop: "4px" }}>{j.message}</div>}
                      {openJob === j.id && detail && detail.import && (
                        <div style={{ marginTop: "8px", border: "1px solid #313742", borderRadius: "6px", padding: "0 10px 8px", fontFamily: "var(--font-mono, monospace)", lineHeight: 1.7, maxHeight: "340px", overflowY: "auto" }}>
                          <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", position: "sticky", top: 0, background: "#22252F", padding: "6px 0", fontFamily: "var(--font-sans)" }}>
                            <span style={{ color: "#A4AAB3" }}>Log</span>
                            <button type="button" style={btn} onClick={() => { navigator.clipboard?.writeText(detail.log || "").then(() => { setCopied(true); setTimeout(() => setCopied(false), 1500); }).catch(() => {}); }}>{copied ? "Copied" : "Copy log"}</button>
                          </div>
                          {(detail.import.stages || []).map((s) => (
                            <div key={s.name}>
                              <span style={{ color: s.status === "ok" ? "#56D364" : s.status === "failed" ? "#F28B82" : s.status === "running" ? "#79B8FF" : "#A4AAB3" }}>{s.name} · {s.status}</span>
                              {(s.checks || []).map((c, k) => (
                                <div key={k} style={{ paddingLeft: "14px" }}><span style={{ color: c.status === "PASS" ? "#56D364" : c.status === "WARN" ? "#E3B341" : "#F28B82" }}>{c.status}</span>{"  "}{c.text}</div>
                              ))}
                            </div>
                          ))}
                        </div>
                      )}
                    </div>
                  ))}
                </div>
              ))}
            </div>
          )}
        </CollapsibleSection>
        <div style={{ gridColumn: 2, gridRow: 1, minWidth: 0, minHeight: 0, display: "flex", flexDirection: "column", gap: "16px", overflow: "hidden" }}>
          <CollapsibleSection
            id="inhouse.import"
            style={{ ...panel, display: "flex", flexDirection: "column", flex: "1 1 0", minWidth: 0, minHeight: 0, height: "100%", overflow: "hidden" }}
          >
            <div style={{ ...header, flex: "0 0 auto" }}>
              <h3 style={title}>Customer dump import</h3>
              <span style={{ color: "#A4AAB3", fontSize: "11px" }}>{engine === "mysql" ? "Each dump is restored as a database on an existing Inhouse MySQL server. The customer's database is never touched." : "Each dump becomes its own RunShore-owned database. The customer's database is never touched."}</span>
            </div>
            <div
              className="inhouse-import-scroll"
              style={{
                padding: "10px 10px",
                display: "grid",
                gridTemplateColumns: "repeat(auto-fit, minmax(145px, 1fr))",
                gap: "8px 10px",
                alignItems: "end",
                flex: "1 1 auto",
                minHeight: 0,
                overflowY: "auto",
                scrollbarGutter: "stable",
              }}
            >
              <div style={{ gridColumn: "1 / -1", color: "#A4AAB3", fontSize: "10px" }}>
                Scroll within this form to reach the remaining fields and Restore.
              </div>
              <div style={{ gridColumn: "1 / -1" }}>
                <span style={label}>1 · Dump file</span>
                <input type="file" onChange={onFile} style={{ ...field, height: "auto", padding: "6px 8px", width: "100%", boxSizing: "border-box" }} />
                {file && (
                  <div style={{ marginTop: "6px", color: "#C9CED5", fontSize: "11px" }}>
                    {file.name} · {(file.size / 1048576).toFixed(1)} MB{detected ? ` · ${detected.note}` : ""}
                  </div>
                )}
              </div>
              <label>
                <span style={label}>Engine</span>
                <select style={{ ...field, width: "100%" }} value={engine} onChange={(e) => { setEngine(e.target.value); setSource(""); setTarget(""); }}>
                  {Object.entries(ENGINE_VERSIONS).map(([id, e]) => <option key={id} value={id}>{e.label}</option>)}
                </select>
              </label>
              <label>
                <span style={label}>2 · Source version (customer)</span>
                <select style={{ ...field, width: "100%" }} value={source} onChange={(e) => { setSource(e.target.value); if (!target) setTarget(e.target.value); }}>
                  <option value="">Choose…</option>
                  {versions.map((v) => <option key={v} value={v}>{v}</option>)}
                </select>
              </label>
              <label>
                <span style={label}>Target version (RunShore)</span>
                <select style={{ ...field, width: "100%" }} value={target} onChange={(e) => setTarget(e.target.value)}>
                  <option value="">Choose…</option>
                  {versions.map((v) => <option key={v} value={v}>{v}</option>)}
                </select>
              </label>
              <label>
                <span style={label}>Source customer database (for comparison)</span>
                <select style={{ ...field, width: "100%" }} value={sourceDb} onChange={(e) => {
                  const v = e.target.value;
                  setSourceDb(v);
                  const db = customerDbs.find((x) => x.name === v);
                  if (db && ENGINE_VERSIONS[db.engine]) setEngine(db.engine);
                  if (v && !name) setName(`${v}-copy`);
                  if (db && !customer) setCustomer(String(db.customer || "").toLowerCase().replace(/[^a-z0-9-]+/g, "-"));
                  if (db && !application) setApplication(String(db.customer || "").toLowerCase().replace(/[^a-z0-9-]+/g, "-"));
                }}>
                  <option value="">{customerDbs.length ? "Choose… (optional)" : "No customer databases linked"}</option>
                  {customerDbs.map((db) => <option key={db.name} value={db.name}>{db.customer} / {db.name} ({db.engine})</option>)}
                </select>
              </label>
              <label>
                <span style={label}>Customer</span>
                <input style={{ ...field, width: "100%", boxSizing: "border-box" }} value={customer} onChange={(e) => setCustomer(e.target.value.toLowerCase())} placeholder="e.g. acme" />
              </label>
              {engine === "mysql" && <label style={{ gridColumn: "1 / -1" }}>
                <span style={label}>Target server</span>
                <select style={{ ...field, width: "100%" }} value={serverId} onChange={(e) => setServerId(e.target.value)}>
                  <option value="">{matchingServers.length ? "Choose a running matching server…" : "No running server matches customer, engine and target version"}</option>
                  {matchingServers.map((s) => <option key={s.id} value={s.id}>{s.id} · {s.version} · {s.state} · {s.context}</option>)}
                </select>
                <span style={{ display: "block", marginTop: "4px", color: matchingServers.length ? "#A4AAB3" : "#E3B341", fontSize: "10px" }}>A matching running server is required. Create it under Databases first; Restore will not create another server or volume.</span>
              </label>}
              <label>
                <span style={label}>Application (groups its databases)</span>
                <input style={{ ...field, width: "100%", boxSizing: "border-box" }} value={application} onChange={(e) => setApplication(e.target.value.toLowerCase())} placeholder="e.g. shop" />
              </label>
              <label>
                <span style={label}>RunShore database name</span>
                <input style={{ ...field, width: "100%", boxSizing: "border-box" }} value={name} onChange={(e) => setName(e.target.value)} placeholder="e.g. acme-mysql-import" />
              </label>
              <div style={{ gridColumn: "1 / -1", display: "flex", alignItems: "center", gap: "12px", flexWrap: "wrap" }}>
                <span style={pill(plan.tone)}>{plan.text}</span>
              </div>
              <div style={{ gridColumn: "1 / -1", display: "flex", alignItems: "center", gap: "12px", flexWrap: "wrap" }}>
                <button type="button" style={canStart ? btnMain : { ...btnMain, opacity: 0.5, cursor: "not-allowed" }} disabled={!canStart} onClick={start}
                  title="Uploads the dump to RunShore and runs: validate, provision, load, verify">
                  {busy ? "Uploading…" : "3 · Restore into RunShore"}
                </button>
                <span style={{ color: error ? "#F28B82" : !canStart && needsSharedServer && matchingServers.length === 0 ? "#E3B341" : "#A4AAB3", fontSize: "11px" }}>{error || (!canStart && needsSharedServer && matchingServers.length === 0 ? "Create a matching MySQL server in Databases before restoring." : `Accepted formats: ${ENGINE_VERSIONS[engine].dump}. Privileged statements are removed and reported, never run.`)}</span>
              </div>
            </div>
          </CollapsibleSection>
        </div>
      </div>
      </div></div>{/* runshore-depth: rs-depth-fill, rs-depth-area */}
    </div>
  );
}
