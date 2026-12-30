// dbplat-observe-assess: Customer Integration > Assess.
// Runs a fresh Discover and Activity reading (read-only) and builds the
// assessment: status, findings with evidence and labels, what could not be
// seen, and the queries RunShore ran. Downloadable as Markdown.
import CollapsibleSection from "../shared/CollapsibleSection"; // runshore-collapse-panels
import { useCallback, useEffect, useState } from "react";
import { getCustomerDatabaseAssessment, listCustomerDatabases, runCustomerDatabaseAssessment } from "./observeApi";
import ContextBadge from "./ContextBadge";
import { dbContext, dbOptionLabel } from "./dbContext";

const btn = { height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A", background: "#272C36", color: "#E3E7EC", fontSize: "11px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)" };
const btnMain = { ...btn, background: "#246B52", borderColor: "#347D63", color: "#FFFFFF" };
const mono = { fontFamily: "var(--font-mono, monospace)", wordBreak: "break-word" };
const card = { background: "#262B34", border: "1px solid #313742", borderRadius: "6px", padding: "10px 12px", minWidth: 0 };

const SEVERITY = {
  high: { bg: "#2D1517", fg: "#F28B82", border: "#6B2C2F", text: "High" },
  medium: { bg: "#2D2410", fg: "#E3B341", border: "#5C4813", text: "Medium" },
  low: { bg: "#1F2A3A", fg: "#79B8FF", border: "#2E4A66", text: "Low" },
  info: { bg: "#262B34", fg: "#A4AAB3", border: "#39404B", text: "Info" },
};
const STATUS = {
  red: { bg: "#2D1517", fg: "#F28B82", border: "#6B2C2F", text: "Red: action needed" },
  amber: { bg: "#2D2410", fg: "#E3B341", border: "#5C4813", text: "Amber: worth attention" },
  green: { bg: "#12261E", fg: "#56D364", border: "#1F5133", text: "Green: no significant findings" },
};
const FACT_LABELS = {
  version: "Version",
  uptime: "Up for",
  schemas: "Schemas",
  tables: "Tables",
  data_and_indexes_mb: "Data and indexes (MB)",
  buffer_pool_mb: "Buffer pool (MB)",
  statistics_since: "Statistics since",
};
const factLabel = (k) => FACT_LABELS[k] || k.replaceAll("_", " ");
const factEntries = (facts) => Object.keys(FACT_LABELS).filter((k) => facts && facts[k] !== undefined).map((k) => [k, facts[k]]);
const pill = (s) => ({ display: "inline-block", padding: "2px 8px", borderRadius: "10px", fontSize: "11px", background: s.bg, color: s.fg, border: `1px solid ${s.border}`, whiteSpace: "nowrap" });

function toMarkdown(a) {
  const lines = [];
  lines.push(`# Database assessment: ${a.customer} / ${a.name}`, "");
  lines.push(`Created ${a.created_at} by RunShore (read-only). Engine: ${a.engine}. Discovery ${a.discovery_at}; activity ${a.activity_at}.`, "");
  lines.push(`**Overall status: ${(STATUS[a.status] || {}).text || a.status}.** ${a.summary}`, "");
  if ((a.actions || []).length) {
    lines.push("## What to do first", "");
    a.actions.forEach((x, i) => lines.push(`${i + 1}. ${x}`));
    lines.push("");
  }
  lines.push("| Fact | Value |", "|---|---|");
  factEntries(a.facts).forEach(([k, v]) => lines.push(`| ${factLabel(k)} | ${v} |`));
  lines.push("", "## Findings", "");
  (a.findings || []).forEach((f, i) => {
    lines.push(`### ${i + 1}. ${f.title}`, "", `- Severity: ${f.severity}`, `- Basis: ${f.label}${f.reference ? ` + reference (${f.reference})` : ""}`, `- Evidence: ${f.evidence}`, `- Impact: ${f.impact}`, `- Action: ${f.action}`, "");
  });
  if ((a.passed || []).length) {
    lines.push("## Checked and fine", "");
    a.passed.forEach((p) => lines.push(`- **${p.title}**: ${p.evidence}`));
    lines.push("");
  }
  lines.push("## What could not be seen", "");
  (a.gaps || []).forEach((g) => lines.push(`- **${g.title}** (${g.label}): ${g.evidence} ${g.action}`));
  lines.push("", "## Read-only queries RunShore ran", "");
  (a.queries_run || []).forEach((q) => lines.push(`- \`${q}\``));
  lines.push("", "Labels: verified = read from the database's own catalogue or settings; observed = measured from activity; customer-supplied = must come from the customer; not verifiable = not visible over a database connection.", "");
  return lines.join("\n");
}

function download(a) {
  const blob = new Blob([toMarkdown(a)], { type: "text/markdown" });
  const url = URL.createObjectURL(blob);
  const link = document.createElement("a");
  link.href = url;
  link.download = `runshore-assessment-${a.name}-${String(a.created_at).slice(0, 10)}.md`;
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

function FindingRow({ f }) {
  const s = SEVERITY[f.severity] || SEVERITY.info;
  return (
    <div style={{ borderTop: "1px solid #313742", padding: "10px 12px", display: "grid", gridTemplateColumns: "minmax(0, 1fr)", gap: "4px", fontSize: "11px", lineHeight: 1.6 }}>
      <div style={{ display: "flex", gap: "8px", alignItems: "center", flexWrap: "wrap" }}>
        <span style={pill(s)}>{s.text}</span>
        <span style={{ ...pill(SEVERITY.info), color: "#C9CED5" }}>{f.label}</span>
        {f.reference && <span style={{ ...pill(SEVERITY.info), color: "#C9CED5" }}>+ reference</span>}
        <span style={{ color: "#F3F6FA", fontWeight: 500, fontSize: "12px" }}>{f.title}</span>
      </div>
      <div><span style={{ color: "#A4AAB3" }}>Evidence: </span><span style={mono}>{f.evidence}</span></div>
      <div><span style={{ color: "#A4AAB3" }}>Impact: </span>{f.impact}</div>
      <div><span style={{ color: "#A4AAB3" }}>Action: </span>{f.action}</div>
      {f.reference && <div><span style={{ color: "#A4AAB3" }}>Reference: </span>{f.reference}</div>}
    </div>
  );
}

export default function AssessPanel({ styles }) {
  const [databases, setDatabases] = useState([]);
  const [selected, setSelected] = useState("");
  const [report, setReport] = useState(null);
  const [checks, setChecks] = useState([]);
  const [message, setMessage] = useState("");
  const [notice, setNotice] = useState(false); // a 409 answer is a notice ("not available yet"), not an error
  const [busy, setBusy] = useState(false);

  const loadSaved = useCallback(async (name) => {
    setReport(null);
    setChecks([]);
    setMessage(""); setNotice(false);
    if (!name) return;
    try {
      const data = await getCustomerDatabaseAssessment(name);
      setReport(data.assessment || null);
    } catch (error) {
      if (error.status !== 404) { setMessage(error.message); setNotice(error.status === 409); }
    }
  }, []);

  useEffect(() => {
    const timer = setTimeout(async () => {
      try {
        const data = await listCustomerDatabases();
        const items = Array.isArray(data.databases) ? data.databases : [];
        setDatabases(items);
        if (items.length) {
          setSelected(items[0].name);
          loadSaved(items[0].name);
        }
      } catch (error) {
        setMessage(error.message); setNotice(error.status === 409);
      }
    }, 0);
    return () => clearTimeout(timer);
  }, [loadSaved]);

  const run = async () => {
    if (!selected) return;
    setBusy(true);
    setMessage(""); setNotice(false);
    setChecks([]);
    try {
      const data = await runCustomerDatabaseAssessment(selected);
      setReport(data.assessment || null);
      setChecks(data.checks || []);
    } catch (error) {
      setMessage(error.message); setNotice(error.status === 409);
      setChecks(error.checks || []);
    } finally {
      setBusy(false);
    }
  };

  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};
  const st = report ? STATUS[report.status] || STATUS.amber : null;
  // dbplat-assess-hide-demo-run: for a demo database RunShore deployed, this action answers "arrive in the next step" (409), so it is not offered; demo assessments run from Recovery and PITR assessment (left panel).
  const isDemo = dbContext(databases.find((d) => d.name === selected)) === "DEMO";

  return (
    <div style={{ display: "flex", flexDirection: "column", gap: "16px" }}>
      <section style={{ ...panel, padding: "12px", flexDirection: "row", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
        <label style={{ display: "flex", alignItems: "center", gap: "8px", fontSize: "11px", color: "#A4AAB3" }}>
          Database
          <select style={{ ...(styles?.formSelect || {}), width: "260px" }} value={selected} onChange={(e) => { setSelected(e.target.value); loadSaved(e.target.value); }}>
            {databases.length === 0 && <option value="">None yet: add one under Connect</option>}
            {databases.map((d) => <option key={d.name} value={d.name}>{dbOptionLabel(d)}</option>)}
          </select>
        </label>
        <ContextBadge db={databases.find((d) => d.name === selected)} />
        {!isDemo && <button type="button" style={btnMain} disabled={busy || !selected} onClick={run}>{busy ? "Assessing (about 15 s)..." : "Run assessment"}</button>}
        {report && <button type="button" style={btn} onClick={() => download(report)}>Download report (Markdown)</button>}
        <span style={{ color: "#A4AAB3", fontSize: "11px" }}>{report ? `Created ${report.created_at}` : isDemo ? "Demo database: run its assessment from Recovery and PITR assessment in the left panel." : "Runs a fresh Discover and Activity reading, then builds the report. Read-only."}</span>
      </section>

      {(message || checks.length > 0) && (
        <section style={{ ...panel, padding: "10px 12px", ...mono, fontSize: "11px", lineHeight: 1.9 }}>
          {checks.map((line, i) => (
            <div key={i}><span style={{ color: line.status === "PASS" ? "#56D364" : line.status === "WARN" ? "#E3B341" : "#F28B82" }}>{line.status}</span>{"  "}{line.text}</div>
          ))}
          {message && <div style={{ color: notice ? "#C9CED5" : "#F28B82", fontFamily: "var(--font-sans)" }}>{message}</div>}
        </section>
      )}

      {report && (
        <>
          <section style={{ ...card, background: st.bg, borderColor: st.border, display: "flex", gap: "14px", alignItems: "center", flexWrap: "wrap" }}>
            <span style={{ fontSize: "16px", fontWeight: 500, color: st.fg }}>{st.text}</span>
            <span style={{ color: "#C9CED5", fontSize: "12px" }}>{report.summary}</span>
          </section>
          {(report.actions || []).length > 0 && (
            <CollapsibleSection id="assess.first" style={panel}>
              <div style={header}><h3 style={title}>What to do first</h3><span style={{ color: "#A4AAB3", fontSize: "11px" }}>From the high and medium findings, then the gaps</span></div>
              <ol style={{ margin: 0, padding: "10px 12px 12px 32px", fontSize: "12px", lineHeight: 1.8, color: "#E3E7EC" }}>
                {report.actions.map((x) => <li key={x}>{x}</li>)}
              </ol>
            </CollapsibleSection>
          )}
          <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(150px, 1fr))", gap: "12px" }}>
            {factEntries(report.facts).map(([k, v]) => (
              <div key={k} style={card}>
                <div style={{ fontSize: "11px", color: "#A4AAB3" }}>{factLabel(k)}</div>
                <div style={{ fontSize: "14px", fontWeight: 500, marginTop: "4px", color: "#F3F6FA", wordBreak: "break-word" }}>{v || "-"}</div>
              </div>
            ))}
          </div>
          <CollapsibleSection id="assess.findings" style={panel}>
            <div style={header}><h3 style={title}>Findings</h3><span style={{ color: "#A4AAB3", fontSize: "11px" }}>Highest severity first</span></div>
            {(report.findings || []).length === 0 && <div style={{ padding: "12px", color: "#A4AAB3", fontSize: "11px" }}>No findings.</div>}
            {(report.findings || []).map((f) => <FindingRow key={f.id} f={f} />)}
          </CollapsibleSection>
          {(report.passed || []).length > 0 && (
            <CollapsibleSection id="assess.passed" style={panel}>
              <div style={header}><h3 style={title}>Checked and fine</h3><span style={{ color: "#A4AAB3", fontSize: "11px" }}>{report.passed.length} checks with nothing to report</span></div>
              <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "11px" }}>
                <tbody>
                  {report.passed.map((p) => (
                    <tr key={p.id}>
                      <td style={{ padding: "7px 12px", borderTop: "1px solid #313742", color: "#56D364", width: "34%" }}>{p.title}</td>
                      <td style={{ padding: "7px 12px", borderTop: "1px solid #313742", color: "#C9CED5", ...mono }}>{p.evidence}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </CollapsibleSection>
          )}
          <CollapsibleSection id="assess.gaps" style={panel}>
            <div style={header}><h3 style={title}>What could not be seen</h3><span style={{ color: "#A4AAB3", fontSize: "11px" }}>Gaps the customer can close</span></div>
            {(report.gaps || []).map((f) => <FindingRow key={f.id} f={f} />)}
          </CollapsibleSection>
          <CollapsibleSection id="assess.queries" style={panel}>
            <div style={header}><h3 style={title}>Read-only queries RunShore ran</h3></div>
            <ul style={{ margin: 0, padding: "10px 12px 12px 30px", fontSize: "11px", lineHeight: 1.8, color: "#C9CED5" }}>
              {(report.queries_run || []).map((q) => <li key={q} style={mono}>{q}</li>)}
            </ul>
            <div style={{ padding: "0 12px 12px", color: "#A4AAB3", fontSize: "11px" }}>
              Labels: verified = read from the database&apos;s own catalogue or settings; observed = measured from activity; customer-supplied = must come from the customer; not verifiable = not visible over a database connection.
            </div>
          </CollapsibleSection>
        </>
      )}
    </div>
  );
}
