// runshore-workspace-remap-v1: INHOUSE > Customer dump import.
// INHOUSE takes a database dump supplied by the customer and restores it into a
// RunShore-owned database. The customer's version may differ from what RunShore runs,
// so the operator chooses the target engine version; a newer target means the restore
// also upgrades. Downgrades are refused.
//
// This screen reads only the first 64 KB of the chosen file, in the browser, to detect
// the engine and source version. Nothing is uploaded until the INHOUSE restore endpoint
// exists (planned step 4); until then Restore is disabled and says why.
import CollapsibleSection from "../shared/CollapsibleSection"; // runshore-collapse-panels
import { TWO_COLUMNS } from "../shared/layout";
import { useEffect, useMemo, useState } from "react";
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

export default function InhouseImportPanel({ styles }) {
  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};

  const [file, setFile] = useState(null);
  const [detected, setDetected] = useState(null);
  const [engine, setEngine] = useState("mysql");
  const [source, setSource] = useState("");
  const [target, setTarget] = useState("");
  const [name, setName] = useState("");
  // runshore-registration-v1: the customer database this dump came from, so the restored copy
  // can be compared with it (observability metrics, reported by Ask AI).
  const [customerDbs, setCustomerDbs] = useState([]);
  const [sourceDb, setSourceDb] = useState("");
  useEffect(() => {
    let gone = false;
    fetch(`${BACKEND_ORIGIN}/api/v1/observe/customer-databases`)
      .then((r) => (r.ok ? r.json() : { databases: [] }))
      .then((d) => { if (!gone) setCustomerDbs((Array.isArray(d.databases) ? d.databases : []).filter((db) => dbContext(db) === "LIVE")); })
      .catch(() => { if (!gone) setCustomerDbs([]); });
    return () => { gone = true; };
  }, []);

  const versions = ENGINE_VERSIONS[engine]?.versions || [];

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

  const stepState = {
    upload: file ? "done" : "todo",
    version: file && source && target && plan.tone !== "bad" ? "done" : "todo",
    restore: "pending",
    upgrade: plan.tone === "warn" ? "pending" : source && target && plan.tone === "ok" ? "skip" : "todo",
    compare: sourceDb ? "pending" : "todo",
  };

  return (
    <div style={{ display: "flex", gap: "24px", alignItems: "stretch", width: "100%", padding: "0 11px", boxSizing: "border-box", minWidth: 0 }}>
      <nav aria-label="INHOUSE menu" style={{ flex: `0 0 ${SIDE_WIDTH}px`, width: `${SIDE_WIDTH}px`, minWidth: `${SIDE_WIDTH}px`, maxWidth: `${SIDE_WIDTH}px`, display: "flex", flexDirection: "column", gap: "6px" }}>
        {/* runshore-menu-no-label: the colour shows the workspace; the first step lines up with the first panel. */}
        {STEPS.map((s, i) => {
          const st = stepState[s.id];
          return (
            <div key={s.id} style={{ padding: "9px 12px", borderRadius: "6px", border: `1px solid ${st === "done" ? ACCENT.border : "#313742"}`, background: st === "done" ? ACCENT.bg : "#22252F", fontSize: "11px" }}>
              <div style={{ fontWeight: 600, fontSize: "12px", color: st === "done" ? ACCENT.fg : "#E3E7EC" }}>
                {i + 1} · {s.label} {st === "done" ? "✓" : ""}
              </div>
              <div style={{ color: "#A4AAB3", marginTop: "2px" }}>{st === "skip" ? "Not needed" : s.desc}</div>
            </div>
          );
        })}
        <div style={{ marginTop: "8px", padding: "8px 10px", border: "1px solid #313742", borderRadius: "6px", color: "#A4AAB3", fontSize: "11px", lineHeight: 1.6 }}>
          Customer-supplied dumps are restored into RunShore-owned databases. The customer's own database is never touched.
        </div>
      </nav>

      {/* runshore-depth: the columns end level with the bottom of the menu (same template as CUSTOMER and DEMO) */}
      <style>{DEPTH_CSS}</style>
      <div className="rs-depth-area"><div className="rs-depth-fill">
      {/* runshore-two-columns: Imported databases | right column: Dump import. */}
      <div className="rs-cols" style={{ flex: "1 1 0", minWidth: 0, display: "grid", gridTemplateColumns: TWO_COLUMNS, gap: "16px", alignItems: "start" }}>

        <CollapsibleSection id="inhouse.imported" style={{ ...panel, gridColumn: 1, gridRow: 1 }}>
          <div style={header}>
            <h3 style={title}>Imported databases</h3>
            <span style={{ color: "#A4AAB3", fontSize: "11px" }}>Restored customer dumps, with source and target version</span>
          </div>
          <div style={{ padding: "14px 12px", color: "#A4AAB3", fontSize: "11px" }}>
            No imported databases yet.
          </div>
        </CollapsibleSection>
        <div style={{ gridColumn: 2, gridRow: 1, minWidth: 0, display: "flex", flexDirection: "column", gap: "16px" }}>
          <CollapsibleSection id="inhouse.import" style={panel}>
            <div style={header}>
              <h3 style={title}>Customer dump import</h3>
              <span style={{ color: "#A4AAB3", fontSize: "11px" }}>The file is read locally to detect its version. Nothing is uploaded yet.</span>
            </div>
            <div style={{ padding: "14px 12px", display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(220px, 1fr))", gap: "14px", alignItems: "end" }}>
              <div style={{ gridColumn: "1 / -1" }}>
                <span style={label}>1 · DUMP FILE</span>
                <input type="file" onChange={onFile} style={{ ...field, height: "auto", padding: "6px 8px", width: "100%", boxSizing: "border-box" }} />
                {file && (
                  <div style={{ marginTop: "6px", color: "#C9CED5", fontSize: "11px" }}>
                    {file.name} · {(file.size / 1048576).toFixed(1)} MB{detected ? ` · ${detected.note}` : ""}
                  </div>
                )}
              </div>
              <label>
                <span style={label}>ENGINE</span>
                <select style={{ ...field, width: "100%" }} value={engine} onChange={(e) => { setEngine(e.target.value); setSource(""); setTarget(""); }}>
                  {Object.entries(ENGINE_VERSIONS).map(([id, e]) => <option key={id} value={id}>{e.label}</option>)}
                </select>
              </label>
              <label>
                <span style={label}>2 · SOURCE VERSION (customer)</span>
                <select style={{ ...field, width: "100%" }} value={source} onChange={(e) => { setSource(e.target.value); if (!target) setTarget(e.target.value); }}>
                  <option value="">Choose…</option>
                  {versions.map((v) => <option key={v} value={v}>{v}</option>)}
                </select>
              </label>
              <label>
                <span style={label}>TARGET VERSION (RunShore)</span>
                <select style={{ ...field, width: "100%" }} value={target} onChange={(e) => setTarget(e.target.value)}>
                  <option value="">Choose…</option>
                  {versions.map((v) => <option key={v} value={v}>{v}</option>)}
                </select>
              </label>
              <label>
                <span style={label}>SOURCE CUSTOMER DATABASE (for comparison)</span>
                <select style={{ ...field, width: "100%" }} value={sourceDb} onChange={(e) => {
                  const v = e.target.value;
                  setSourceDb(v);
                  const db = customerDbs.find((x) => x.name === v);
                  if (db && ENGINE_VERSIONS[db.engine]) setEngine(db.engine);
                  if (v && !name) setName(`${v}-copy`);
                }}>
                  <option value="">{customerDbs.length ? "Choose… (optional)" : "No customer databases linked"}</option>
                  {customerDbs.map((db) => <option key={db.name} value={db.name}>{db.customer} / {db.name} ({db.engine})</option>)}
                </select>
              </label>
              <label>
                <span style={label}>RUNSHORE DATABASE NAME</span>
                <input style={{ ...field, width: "100%", boxSizing: "border-box" }} value={name} onChange={(e) => setName(e.target.value)} placeholder="e.g. acme-mysql-import" />
              </label>
              <div style={{ gridColumn: "1 / -1", display: "flex", alignItems: "center", gap: "12px", flexWrap: "wrap" }}>
                <span style={pill(plan.tone)}>{plan.text}</span>
              </div>
              <div style={{ gridColumn: "1 / -1", display: "flex", alignItems: "center", gap: "12px", flexWrap: "wrap" }}>
                <button type="button" style={{ ...btnMain, opacity: 0.5, cursor: "not-allowed" }} disabled title="Needs the INHOUSE restore endpoint (planned step 4).">
                  3 · Restore into RunShore
                </button>
                <span style={{ color: "#A4AAB3", fontSize: "11px" }}>Accepted formats: {ENGINE_VERSIONS[engine].dump}. Restore arrives with the backend update (step 4).</span>
              </div>
            </div>
          </CollapsibleSection>
        </div>
      </div>
      </div></div>{/* runshore-depth: rs-depth-fill, rs-depth-area */}
    </div>
  );
}
