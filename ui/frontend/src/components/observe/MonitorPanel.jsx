// dbplat-observe-monitor: Customer Integration > Monitor.
// What PMM knows about a customer database: registration, collector agents,
// whether the database is up and when PMM last collected from it, plus links
// to the PMM dashboards filtered to this database and customer.
import { useCallback, useEffect, useState } from "react";
import { checkCustomerDatabaseMonitoring, listCustomerDatabases, openPMM } from "./observeApi";
import ContextBadge from "./ContextBadge";
import { dbOptionLabel } from "./dbContext";

const btn = { height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A", background: "#272C36", color: "#E3E7EC", fontSize: "12px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)" };
const btnMain = { ...btn, background: "#1F6FEB", borderColor: "#2F81F7", color: "#FFFFFF" };
const card = { background: "#262B34", border: "1px solid #313742", borderRadius: "6px", padding: "10px 12px", minWidth: 0 };
const mono = { fontFamily: "var(--font-mono, monospace)" };

// Times come from PMM's own clock: the sample age is worked out by PMM, so a
// browser or VM clock difference cannot distort it, and it does not keep
// growing while the page stays open.
const clock = (epochSeconds) => (epochSeconds ? new Date(Number(epochSeconds) * 1000).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" }) : "-");
function sampleAge(state) {
  if (state?.sample_age_s === null || state?.sample_age_s === undefined) return "-";
  const s = Math.max(0, Number(state.sample_age_s));
  if (s < 90) return `${s} s before the check`;
  if (s < 5400) return `${Math.round(s / 60)} min before the check`;
  return `${Math.round(s / 3600)} h before the check`;
}

export default function MonitorPanel({ styles }) {
  const [databases, setDatabases] = useState([]);
  const [selected, setSelected] = useState("");
  const [state, setState] = useState(null);
  const [checks, setChecks] = useState([]);
  const [message, setMessage] = useState("");
  const [notice, setNotice] = useState(false); // a 409 answer is a notice ("not available yet"), not an error
  const [busy, setBusy] = useState(false);

  const check = useCallback(async (name) => {
    if (!name) return;
    setBusy(true);
    setMessage(""); setNotice(false);
    setChecks([]);
    try {
      const data = await checkCustomerDatabaseMonitoring(name);
      setState(data.monitor || null);
      setChecks(data.checks || []);
    } catch (error) {
      setState(error.monitor || null);
      setMessage(error.message); setNotice(error.status === 409);
      setChecks(error.checks || []);
    } finally {
      setBusy(false);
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
          check(items[0].name);
        }
      } catch (error) {
        setMessage(error.message); setNotice(error.status === 409);
      }
    }, 0);
    return () => clearTimeout(timer);
  }, [check]);

  const db = databases.find((d) => d.name === selected);
  const open = async (path) => {
    try {
      await openPMM(path);
    } catch (error) {
      setMessage(error.message); setNotice(error.status === 409);
    }
  };
  const svc = encodeURIComponent(selected);
  // PMM's instance summary dashboard for this database's engine.
  const dash = db?.engine === "postgresql" ? { uid: "postgresql-instance-summary", label: "PostgreSQL" } : { uid: "mysql-instance-summary", label: "MySQL" };
  const cust = encodeURIComponent(db?.customer || "");
  const agents = state?.agents || [];
  const running = agents.filter((a) => a.status === "Running").length;
  const panel = styles?.panel || {};

  return (
    <div style={{ display: "flex", flexDirection: "column", gap: "16px" }}>
      <section style={{ ...panel, padding: "12px", flexDirection: "row", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
        <label style={{ display: "flex", alignItems: "center", gap: "8px", fontSize: "12px", color: "#A4AAB3" }}>
          Database
          <select style={{ ...(styles?.formSelect || {}), width: "260px" }} value={selected} onChange={(e) => { setSelected(e.target.value); setState(null); check(e.target.value); }}>
            {databases.length === 0 && <option value="">None yet: add one under Connect</option>}
            {databases.map((d) => <option key={d.name} value={d.name}>{dbOptionLabel(d)}</option>)}
          </select>
        </label>
        <ContextBadge db={databases.find((d) => d.name === selected)} />
        <button type="button" style={btnMain} disabled={busy || !selected} onClick={() => check(selected)}>{busy ? "Checking..." : "Check monitoring"}</button>
        <button type="button" style={btn} disabled={!selected} onClick={() => open(`/graph/d/${dash.uid}/${dash.uid}?var-service_name=${svc}`)}>Open {dash.label} dashboard</button>
        <button type="button" style={btn} disabled={!selected} onClick={() => open(`/pmm-ui/graph/d/pmm-qan/pmm-query-analytics?var-environment=${db?.owner === "runshore" ? "demo" : "customer"}&var-service_name=${svc}&var-customer=${cust}`)}>Open Query Analytics</button>
        <span style={{ color: "#A4AAB3", fontSize: "12px" }}>Asks PMM only. The customer database is not touched.</span>
      </section>

      {(message || checks.length > 0) && (
        <section style={{ ...panel, padding: "10px 12px", ...mono, fontSize: "12px", lineHeight: 1.9 }}>
          {checks.map((line, i) => (
            <div key={i}><span style={{ color: line.status === "PASS" ? "#56D364" : line.status === "WARN" ? "#E3B341" : "#F28B82" }}>{line.status}</span>{"  "}{line.text}</div>
          ))}
          {message && <div style={{ color: notice ? "#C9CED5" : "#F28B82", fontFamily: "var(--font-sans)" }}>{message}</div>}
        </section>
      )}

      {state && (
        <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(170px, 1fr))", gap: "12px" }}>
          {[
            ["Registered in PMM", state.registered ? "Yes" : "No", state.registered ? "#56D364" : "#F28B82"],
            ["Collectors running", agents.length ? `${running} of ${agents.length}` : "-", agents.length && running === agents.length ? "#56D364" : "#E3B341"],
            ["Database up (PMM)", state.up === 1 ? "Up" : state.up === 0 ? "Down" : "No data yet", state.up === 1 ? "#56D364" : state.up === 0 ? "#F28B82" : "#E3B341"],
            ["Last collected", clock(state.last_sample), state.sample_age_s > 120 ? "#E3B341" : "#F3F6FA", `${sampleAge(state)}; checked at ${clock(state.checked_at)}`],
          ].map(([label, value, color, note]) => (
            <div key={label} style={card}>
              <div style={{ fontSize: "12px", color: "#A4AAB3" }}>{label}</div>
              <div style={{ fontSize: "17px", fontWeight: 500, marginTop: "4px", color }}>{value}</div>
              {note && <div style={{ fontSize: "11px", color: "#A4AAB3", marginTop: "2px" }}>{note}</div>}
            </div>
          ))}
        </div>
      )}

      {agents.length > 0 && (
        <section style={panel}>
          <div style={styles?.panelHeader || {}}><h3 style={styles?.panelTitle || {}}>PMM collectors</h3><span style={{ color: "#A4AAB3", fontSize: "12px" }}>Running inside PMM; they read the customer database with the read-only account</span></div>
          <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "12px" }}>
            <tbody>
              {agents.map((a) => (
                <tr key={a.type}><td style={{ padding: "7px 12px", borderTop: "1px solid #313742", ...mono }}>{a.type}</td><td style={{ padding: "7px 12px", borderTop: "1px solid #313742", color: a.status === "Running" ? "#56D364" : "#E3B341" }}>{a.status}</td></tr>
              ))}
            </tbody>
          </table>
        </section>
      )}

      <div style={{ ...card, fontSize: "12px", color: "#A4AAB3", lineHeight: 1.7 }}>
        Dashboards open in PMM at https://127.0.0.1:18443 (RunShore starts the port forward). On the Mac viewing the Linux VM, the PMM tunnel must be running for the link to open. Monitoring separation is by labels: environment={db?.owner === "runshore" ? "demo" : "customer"}, customer={db?.customer || "-"}. Sybase ASE is not supported by PMM.
      </div>
    </div>
  );
}
