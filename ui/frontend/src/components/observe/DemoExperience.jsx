import React, { useState } from "react";

// Self-contained product familiarisation. This component uses illustrative data
// and local UI state only; it does not call RunShore APIs or operate infrastructure.
const TOPICS = [
  ["welcome", "Overview", "How the RunShore workspace fits together"],
  ["databases", "Databases", "Understand the database inventory"],
  ["discover", "Discover", "Inspect database structure"],
  ["activity", "Activity", "Follow operations and execution evidence"],
  ["assess", "Assess", "Review backup and recovery readiness"],
  ["monitor", "Monitor", "Compare observability across databases"],
  ["workload", "Workload", "Explore controlled workload testing"],
  ["recovery", "Recovery", "Understand restore, PITR and failover"],
];

const DBS = [
  { name: "orders-mysql", engine: "MySQL 8.0", platform: "Kubernetes", role: "Primary", size: "18.4 GB", status: "Healthy" },
  { name: "ledger-postgres", engine: "PostgreSQL 16", platform: "On-premises", role: "Primary", size: "42.7 GB", status: "Healthy" },
  { name: "reporting-ase", engine: "SAP ASE 16.1", platform: "Virtual machine", role: "Primary", size: "96.2 GB", status: "Attention" },
];

const EVENTS = [
  ["14:32:08", "BACKUP", "orders-mysql", "Full backup completed", "SUCCESS"],
  ["14:29:41", "MONITOR", "ledger-postgres", "Collector heartbeat received", "SUCCESS"],
  ["14:27:16", "ASSESS", "reporting-ase", "Recovery evidence reviewed", "INFO"],
  ["14:24:03", "WORKLOAD", "orders-mysql", "Sample transaction batch completed", "SUCCESS"],
  ["14:21:52", "DISCOVER", "ledger-postgres", "Schema inventory refreshed", "SUCCESS"],
];

const C = {
  panel: "#202630", panelAlt: "#252C37", border: "#343D49", text: "#EBEEF1",
  muted: "#A4AAB3", faint: "#7C8795", blue: "#79B8FF", green: "#56D364",
  amber: "#E3B341", red: "#F28B82",
};
const button = {
  height: 32, padding: "0 12px", borderRadius: 4, border: `1px solid ${C.border}`,
  background: C.panelAlt, color: C.text, fontSize: 11, cursor: "pointer",
  fontFamily: "var(--font-sans, system-ui, sans-serif)",
};
const panel = { background: C.panel, border: `1px solid ${C.border}`, borderRadius: 6, minWidth: 0 };
const th = { padding: "9px 11px", borderBottom: `1px solid ${C.border}`, textAlign: "left", color: C.muted, fontWeight: 500, whiteSpace: "nowrap" };
const td = { padding: "10px 11px", borderBottom: `1px solid ${C.border}`, color: C.text, whiteSpace: "nowrap" };
const cap = { color: C.muted, fontSize: 10, letterSpacing: "0.08em", textTransform: "uppercase" };

function Pill({ children, tone = C.green }) {
  return <span style={{ display: "inline-flex", padding: "3px 7px", borderRadius: 3, border: `1px solid ${tone}55`, background: `${tone}18`, color: tone, fontSize: 10, whiteSpace: "nowrap" }}>{children}</span>;
}

function Metric({ name, value, suffix = "", tone = C.blue }) {
  return <div style={{ ...panel, padding: 13 }}>
    <div style={cap}>{name}</div>
    <div style={{ marginTop: 7, fontSize: 21, fontWeight: 500, color: tone, fontVariantNumeric: "tabular-nums" }}>
      {value}<span style={{ fontSize: 10, color: C.muted, marginLeft: 4 }}>{suffix}</span>
    </div>
  </div>;
}

function Heading({ title, subtitle, status }) {
  return <div style={{ display: "flex", justifyContent: "space-between", alignItems: "flex-start", flexWrap: "wrap", gap: 10, marginBottom: 14 }}>
    <div>
      <div style={{ fontSize: 16, fontWeight: 500, color: C.text }}>{title}</div>
      <div style={{ marginTop: 4, color: C.muted, fontSize: 11 }}>{subtitle}</div>
    </div>
    {status && <Pill tone={C.amber}>{status}</Pill>}
  </div>;
}

export default function DemoExperience() {
  const [active, setActive] = useState("welcome");
  const [visited, setVisited] = useState(["welcome"]);
  const [workloadRun, setWorkloadRun] = useState(false);
  const [recoveryRun, setRecoveryRun] = useState(false);

  const index = Math.max(0, TOPICS.findIndex(([id]) => id === active));
  const topic = TOPICS[index];
  const progress = Math.round(visited.length / TOPICS.length * 100);

  const openTopic = (id) => {
    setActive(id);
    setVisited((done) => done.includes(id) ? done : [...done, id]);
  };
  const move = (delta) => openTopic(TOPICS[Math.max(0, Math.min(TOPICS.length - 1, index + delta))][0]);

  let body;
  if (active === "welcome") {
    body = <>
      <Heading title="Explore RunShore" subtitle="A guided introduction to the database assessment and operations workspace." status="GUIDED DEMO" />
      <section style={{ ...panel, padding: 18, marginBottom: 13, background: "linear-gradient(120deg, #202B39, #202630)" }}>
        <div style={{ color: C.blue, fontSize: 10, letterSpacing: "0.12em", fontWeight: 500 }}>RUNSHORE DATABASE PLATFORM</div>
        <div style={{ color: C.text, fontSize: 21, fontWeight: 500, marginTop: 9 }}>Assess. Observe. Recover. Improve.</div>
        <p style={{ color: C.muted, fontSize: 12, maxWidth: 720, lineHeight: 1.7, margin: "8px 0 0" }}>
          Explore a sample database estate through discovery, activity review, recovery assessment and monitoring. The examples are illustrative; this experience does not connect to customer systems or deploy infrastructure.
        </p>
      </section>
      <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(190px, 1fr))", gap: 10 }}>
        {[
          ["01", "Discover", "Inspect engines, schemas and inventory."],
          ["02", "Observe", "Follow activity, workload and execution evidence."],
          ["03", "Assess", "Understand backup and recovery readiness."],
          ["04", "Monitor", "Review health, collectors and service metrics."],
        ].map(([number, title, text]) => <div key={number} style={{ ...panel, padding: 14 }}>
          <div style={{ color: C.blue, fontSize: 10, fontWeight: 500 }}>{number}</div>
          <div style={{ color: C.text, fontSize: 13, fontWeight: 500, marginTop: 7 }}>{title}</div>
          <div style={{ color: C.muted, fontSize: 11, lineHeight: 1.6, marginTop: 5 }}>{text}</div>
        </div>)}
      </div>
      <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(140px, 1fr))", gap: 9, marginTop: 13 }}>
        <Metric name="Sample databases" value="03" suffix="targets" />
        <Metric name="Healthy" value="02" suffix="of 3" tone={C.green} />
        <Metric name="Assessment score" value="82" suffix="/ 100" tone={C.amber} />
      </div>
    </>;
  } else if (active === "databases") {
    body = <>
      <Heading title="Database inventory" subtitle="One inventory can contain multiple engines and deployment locations." status="3 SAMPLE TARGETS" />
      <div style={{ ...panel, overflowX: "auto" }}>
        <table style={{ width: "100%", borderCollapse: "collapse", fontSize: 11, minWidth: 680 }}>
          <thead><tr>{["Database", "Engine", "Platform", "Role", "Size", "Status"].map((x) => <th key={x} style={th}>{x}</th>)}</tr></thead>
          <tbody>{DBS.map((db) => <tr key={db.name}>
            <td style={{ ...td, fontWeight: 500 }}>{db.name}</td><td style={td}>{db.engine}</td><td style={td}>{db.platform}</td><td style={td}>{db.role}</td><td style={td}>{db.size}</td>
            <td style={td}><Pill tone={db.status === "Healthy" ? C.green : C.amber}>{db.status}</Pill></td>
          </tr>)}</tbody>
        </table>
      </div>
      <p style={{ color: C.muted, fontSize: 11, lineHeight: 1.7 }}>CUSTOMER represents customer-owned connections. INHOUSE represents RunShore-owned platform databases. DEMO uses fictional targets so you can learn the same concepts without registering a real connection.</p>
    </>;
  } else if (active === "discover") {
    body = <>
      <Heading title="Discover" subtitle="Inspect database structure before assessment or operations." status="READ-ONLY EXAMPLE" />
      <div style={{ display: "grid", gridTemplateColumns: "minmax(180px, 0.8fr) minmax(260px, 1.5fr)", gap: 12 }}>
        <div style={{ ...panel, padding: 13 }}>
          <div style={cap}>orders-mysql · schemas</div>
          {["orders", "customers", "products", "audit"].map((name, i) => <div key={name} style={{ padding: "10px 4px", borderBottom: `1px solid ${C.border}`, color: i === 0 ? C.blue : C.text, fontSize: 11 }}>{name}<span style={{ float: "right", color: C.faint }}>{[12, 8, 6, 4][i]} tables</span></div>)}
        </div>
        <div style={{ ...panel, padding: 13 }}>
          <div style={cap}>Selected schema · orders</div>
          <div style={{ display: "grid", gridTemplateColumns: "repeat(2, minmax(0, 1fr))", gap: 9, marginTop: 12 }}>
            <Metric name="Tables" value="12" /><Metric name="Rows" value="284k" /><Metric name="Indexes" value="31" /><Metric name="Largest table" value="orders" suffix="86k rows" />
          </div>
          <p style={{ color: C.muted, fontSize: 11, lineHeight: 1.6 }}>Discovery presents structure and metadata. It does not change the source database.</p>
        </div>
      </div>
    </>;
  } else if (active === "activity") {
    body = <>
      <Heading title="Activity" subtitle="The central operational timeline brings commands, results and evidence together." status="SAMPLE EVENTS" />
      <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(145px, 1fr))", gap: 9, marginBottom: 12 }}>
        <Metric name="Operations today" value="24" /><Metric name="Successful" value="22" tone={C.green} /><Metric name="Needs attention" value="02" tone={C.amber} />
      </div>
      <div style={{ ...panel, overflowX: "auto" }}>
        <table style={{ width: "100%", borderCollapse: "collapse", fontSize: 11, minWidth: 620 }}>
          <thead><tr>{["Time", "Type", "Database", "Event", "Result"].map((x) => <th key={x} style={th}>{x}</th>)}</tr></thead>
          <tbody>{EVENTS.map((event, i) => <tr key={`${event[0]}-${i}`}>{event.map((value, j) => <td key={j} style={{ ...td, color: j === 4 ? (value === "SUCCESS" ? C.green : C.amber) : C.text }}>{value}</td>)}</tr>)}</tbody>
        </table>
      </div>
      <p style={{ color: C.muted, fontSize: 11, lineHeight: 1.6 }}>In the operational workspace, Activity is where you follow execution output and return to evidence from completed runs.</p>
    </>;
  } else if (active === "assess") {
    body = <>
      <Heading title="Recovery assessment" subtitle="A sample report illustrates how RunShore evaluates backup and recovery evidence." status="ILLUSTRATIVE SCORE" />
      <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(160px, 1fr))", gap: 9, marginBottom: 12 }}>
        <Metric name="Assessment score" value="82" suffix="/ 100" tone={C.amber} /><Metric name="Last full backup" value="02:00" suffix="today" />
        <Metric name="PITR window" value="7d" suffix="sample policy" /><Metric name="Restore test" value="Passed" tone={C.green} />
      </div>
      <div style={{ ...panel, padding: 14 }}>
        <div style={cap}>Assessment findings</div>
        {[
          ["Backup coverage", "Full backup and incremental chain found", C.green],
          ["Point-in-time recovery", "Transaction log sequence is continuous", C.green],
          ["Restore validation", "Sample restore completed within target", C.green],
          ["Off-site copy", "Evidence is present but retention needs review", C.amber],
        ].map(([title, description, tone]) => <div key={title} style={{ padding: "11px 0", borderBottom: `1px solid ${C.border}`, display: "flex", justifyContent: "space-between", alignItems: "center", gap: 12, flexWrap: "wrap" }}>
          <div><div style={{ color: C.text, fontSize: 11, fontWeight: 500 }}>{title}</div><div style={{ color: C.muted, fontSize: 10, marginTop: 3 }}>{description}</div></div>
          <Pill tone={tone}>{tone === C.green ? "PASS" : "REVIEW"}</Pill>
        </div>)}
      </div>
    </>;
  } else if (active === "monitor") {
    body = <>
      <Heading title="Monitor" subtitle="Compare health and telemetry across multiple database targets." status="SAMPLE TELEMETRY" />
      <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(145px, 1fr))", gap: 9, marginBottom: 12 }}>
        <Metric name="Orders query p95" value="18" suffix="ms" /><Metric name="Transactions" value="1,240" suffix="/ sec" /><Metric name="CPU" value="42" suffix="%" tone={C.green} /><Metric name="Memory" value="68" suffix="%" tone={C.amber} />
      </div>
      <div style={{ ...panel, padding: 14 }}>
        <div style={cap}>Collector coverage · sample targets</div>
        {DBS.map((db, i) => <div key={db.name} style={{ display: "grid", gridTemplateColumns: "minmax(120px, 1fr) minmax(100px, 2fr) 70px", gap: 12, alignItems: "center", padding: "12px 0", borderBottom: `1px solid ${C.border}` }}>
          <span style={{ color: C.text, fontSize: 11 }}>{db.name}</span>
          <div style={{ height: 7, background: "#11161E", borderRadius: 5, overflow: "hidden" }}><div style={{ width: `${[100, 100, 72][i]}%`, height: "100%", background: i === 2 ? C.amber : C.green }} /></div>
          <span style={{ color: i === 2 ? C.amber : C.green, fontSize: 10 }}>{["100%", "100%", "72%"][i]}</span>
        </div>)}
      </div>
    </>;
  } else if (active === "workload") {
    body = <>
      <Heading title="Workload testing" subtitle="Explore a controlled workload without sending queries to a real database." status="LOCAL SIMULATION" />
      <div style={{ ...panel, padding: 16 }}>
        <div style={{ fontSize: 13, color: C.text, fontWeight: 500 }}>Customer orders workload</div>
        <p style={{ color: C.muted, fontSize: 11, lineHeight: 1.6 }}>A representative read/write mix against the fictional orders-mysql dataset.</p>
        <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}><Pill>70% reads</Pill><Pill>30% writes</Pill><Pill>60 seconds · sample</Pill></div>
        <button type="button" style={{ ...button, marginTop: 16, borderColor: C.blue, color: C.blue }} onClick={() => setWorkloadRun(true)}>Run sample workload</button>
        {workloadRun && <div role="status" style={{ marginTop: 14, padding: 12, border: `1px solid ${C.green}66`, borderRadius: 5, background: "#153024" }}>
          <div style={{ color: C.green, fontWeight: 500, fontSize: 11 }}>Sample workload complete</div>
          <div style={{ color: C.text, fontSize: 11, marginTop: 5 }}>1,240 transactions/sec · 18 ms p95 · 0.2% simulated errors</div>
          <div style={{ color: C.muted, fontSize: 10, marginTop: 5 }}>UI-only simulation. No SQL was executed.</div>
        </div>}
      </div>
    </>;
  } else {
    body = <>
      <Heading title="Recovery workflow" subtitle="Understand restore, point-in-time recovery and failover validation." status="SAFE SIMULATION" />
      <div style={{ ...panel, padding: 15 }}>
        <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(150px, 1fr))", gap: 9 }}>
          {[
            ["01", "Backup", "Establish a known recovery point."],
            ["02", "Replay logs", "Select the target time for PITR."],
            ["03", "Restore", "Recover into an isolated target."],
            ["04", "Validate", "Check application and data consistency."],
          ].map(([n, title, description]) => <div key={n} style={{ background: C.panelAlt, border: `1px solid ${C.border}`, borderRadius: 5, padding: 12 }}>
            <div style={{ color: C.blue, fontSize: 10 }}>{n}</div><div style={{ color: C.text, fontSize: 12, fontWeight: 500, marginTop: 6 }}>{title}</div><div style={{ color: C.muted, fontSize: 10, lineHeight: 1.5, marginTop: 5 }}>{description}</div>
          </div>)}
        </div>
        <button type="button" style={{ ...button, marginTop: 16, borderColor: C.amber, color: C.amber }} onClick={() => setRecoveryRun(true)}>Simulate recovery sequence</button>
        {recoveryRun && <div role="status" style={{ marginTop: 14, padding: 12, border: `1px solid ${C.green}66`, borderRadius: 5, background: "#153024", color: C.green, fontSize: 11 }}>Sample recovery completed. Restore validation: PASSED. No database or infrastructure operation was performed.</div>}
      </div>
    </>;
  }

  return <div className="runshore-guided-demo" style={{ display: "flex", gap: 18, alignItems: "stretch", width: "100%", minWidth: 0, height: "calc(100svh - 230px)", minHeight: 480, maxHeight: 860, padding: "0 11px", boxSizing: "border-box", color: C.text }}>
    <nav aria-label="DEMO learning topics" style={{ flex: "0 0 220px", minWidth: 190, display: "flex", flexDirection: "column", gap: 5, minHeight: 0, overflowY: "auto", paddingRight: 2 }}>
      <div style={{ padding: "2px 4px 8px" }}>
        <div style={{ color: C.amber, fontSize: 10, letterSpacing: "0.12em", fontWeight: 500 }}>DEMO · LEARN RUNSHORE</div>
        <div style={{ color: C.muted, fontSize: 10, marginTop: 5, lineHeight: 1.5 }}>Choose a topic or follow the guided sequence.</div>
      </div>
      {TOPICS.map(([id, title, detail], i) => {
        const selected = id === active;
        const complete = visited.includes(id);
        return <button key={id} type="button" onClick={() => openTopic(id)} aria-current={selected ? "page" : undefined}
          style={{ textAlign: "left", padding: "9px 10px", borderRadius: 5, cursor: "pointer", border: `1px solid ${selected ? "#5C4813" : C.border}`, background: selected ? "#2D2410" : "#202630", color: selected ? C.amber : C.text, fontFamily: "var(--font-sans, system-ui, sans-serif)" }}>
          <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 8 }}>
            <span style={{ fontSize: 11, fontWeight: 500 }}>{String(i + 1).padStart(2, "0")} · {title}</span>
            <span style={{ color: complete ? C.green : C.faint, fontSize: 10 }}>{complete ? "✓" : "○"}</span>
          </div>
          <div style={{ marginTop: 3, color: C.muted, fontSize: 10, lineHeight: 1.4 }}>{detail}</div>
        </button>;
      })}
      <div style={{ ...panel, padding: 11, marginTop: 5 }}>
        <div style={cap}>Your progress</div>
        <div style={{ height: 5, borderRadius: 4, background: "#11161E", overflow: "hidden", marginTop: 8 }}>
          <div style={{ width: `${progress}%`, height: "100%", background: C.amber }} />
        </div>
        <div style={{ color: C.muted, fontSize: 10, marginTop: 6 }}>{visited.length} of {TOPICS.length} topics explored</div>
      </div>
    </nav>

    <main style={{ ...panel, flex: "1 1 0", display: "flex", flexDirection: "column", minWidth: 0, minHeight: 0, overflow: "hidden" }}>
      <header style={{ padding: "12px 15px", borderBottom: `1px solid ${C.border}`, display: "flex", alignItems: "center", justifyContent: "space-between", flexWrap: "wrap", gap: 10 }}>
        <div>
          <div style={{ color: C.text, fontSize: 12, fontWeight: 500 }}>Guided product familiarisation</div>
          <div style={{ color: C.muted, fontSize: 10, marginTop: 3 }}>Topic {index + 1} of {TOPICS.length} · {topic[1]}</div>
        </div>
        <Pill tone={C.amber}>SAMPLE DATA · NO LIVE CONNECTIONS</Pill>
      </header>
      <div style={{ flex: "1 1 auto", minHeight: 0, overflowY: "auto", overscrollBehavior: "contain", padding: 15 }}>
        {body}
      </div>
      <footer style={{ padding: "10px 15px", borderTop: `1px solid ${C.border}`, display: "flex", alignItems: "center", justifyContent: "space-between", gap: 10 }}>
        <button type="button" style={button} disabled={index === 0} onClick={() => move(-1)}>Previous</button>
        <div style={{ color: C.muted, fontSize: 10 }}>{progress}% explored</div>
        <button type="button" style={{ ...button, borderColor: C.amber, color: C.amber }} disabled={index === TOPICS.length - 1} onClick={() => move(1)}>Next topic →</button>
      </footer>
    </main>
  </div>;
}
