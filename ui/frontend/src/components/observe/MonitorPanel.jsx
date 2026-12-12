// dbplat-observe-monitor: Customer Integration > Monitor.
// What PMM knows about a customer database: registration, collector agents,
// whether the database is up and when PMM last collected from it, plus links
// to the PMM dashboards filtered to this database and customer.
import CollapsibleSection from "../shared/CollapsibleSection"; // runshore-collapse-panels
import { useCallback, useEffect, useState } from "react";
import { checkCustomerDatabaseMonitoring, listCustomerDatabases, openPMM, openSplunkPage } from "./observeApi";
import ContextBadge from "./ContextBadge";
import { dbOptionLabel } from "./dbContext";
import { getConnectionInfo } from "../../services/connectionService"; // runshore-monitor-links: one source for the tools' addresses

const btn = { height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A", background: "#272C36", color: "#E3E7EC", fontSize: "11px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)" };
const btnMain = { ...btn, background: "#246B52", borderColor: "#347D63", color: "#FFFFFF" };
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

// Collector status words and colours (one line per observability tool, from the backend).
const COLLECTOR_STATUS = {
  registered: ["Registered", "#56D364"],
  not_registered: ["Not registered", "#F28B82"],
  unknown: ["-", "#A4AAB3"],
  not_connected: ["Not connected", "#A4AAB3"],
  not_supported: ["Not supported", "#6B7280"],
};

// Monitor (LIVE and DEMO): for the chosen database, the monitoring check (registered or not, the
// tiles), the Collector table (one row per observability tool: PMM, New Relic, Splunk, ... with its
// collectors) and the PMM dashboard and Query Analytics links. The check runs when the screen opens.
export default function MonitorPanel({ styles }) {
  const [databases, setDatabases] = useState([]);
  const [selected, setSelected] = useState("__all__");
  const [state, setState] = useState(null);
  const [collectors, setCollectors] = useState([]);
  const [checks, setChecks] = useState([]);
  const [message, setMessage] = useState("");
  const [notice, setNotice] = useState(false); // a 409 answer is a notice ("not available yet"), not an error
  const [busy, setBusy] = useState(false);
  const [allResults, setAllResults] = useState([]);
  const [splunkUI, setSplunkUI] = useState(""); // runshore-monitor-links: Splunk Web, as the Connect button shows it
  useEffect(() => { getConnectionInfo().then((d) => setSplunkUI(d?.splunk?.webUI || "")).catch(() => {}); }, []);

  const check = useCallback(async (name) => {
    if (!name) return;
    setBusy(true);
    setMessage(""); setNotice(false);
    setChecks([]);
    try {
      const data = await checkCustomerDatabaseMonitoring(name);
      setState(data.monitor || null);
      setCollectors(Array.isArray(data.collectors) ? data.collectors : []);
      setChecks(data.checks || []);
    } catch (error) {
      setState(error.monitor || null);
      setCollectors(Array.isArray(error.collectors) ? error.collectors : []);
      setMessage(error.message); setNotice(error.status === 409);
      setChecks(error.checks || []);
    } finally {
      setBusy(false);
    }
  }, []);

  const checkAll = useCallback(async (items) => {
    const targets = Array.isArray(items) ? items : [];
    setState(null);
    setCollectors([]);
    setChecks([]);
    setMessage("");
    setNotice(false);
    setBusy(true);
    if (targets.length === 0) {
      setAllResults([]);
      setBusy(false);
      return;
    }

    const results = new Array(targets.length);
    let cursor = 0;
    const worker = async () => {
      while (cursor < targets.length) {
        const index = cursor++;
        const target = targets[index];
        try {
          const data = await checkCustomerDatabaseMonitoring(target.name);
          results[index] = {
            name: target.name,
            monitor: data.monitor || null,
            collectors: Array.isArray(data.collectors) ? data.collectors : [],
            checks: Array.isArray(data.checks) ? data.checks : [],
            message: "",
            notice: false,
          };
        } catch (error) {
          results[index] = {
            name: target.name,
            monitor: error.monitor || null,
            collectors: Array.isArray(error.collectors) ? error.collectors : [],
            checks: Array.isArray(error.checks) ? error.checks : [],
            message: error.message || "Monitoring check failed.",
            notice: error.status === 409,
          };
        }
      }
    };
    try {
      await Promise.all(Array.from(
        { length: Math.min(4, targets.length) },
        () => worker(),
      ));
      setAllResults(results);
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
          setSelected("__all__");
          checkAll(items);
        } else {
          setSelected("");
          setAllResults([]);
        }
      } catch (error) {
        setMessage(error.message); setNotice(error.status === 409);
      }
    }, 0);
    return () => clearTimeout(timer);
  }, [checkAll]);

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
  // runshore-dash-map: one entry per engine PMM supports; an engine without one (SAP ASE) shows no PMM buttons.
  const dash = { mysql: { uid: "mysql-instance-summary", label: "MySQL" }, postgresql: { uid: "postgresql-instance-summary", label: "PostgreSQL" },
    mongodb: { uid: "mongodb-instance-summary", label: "MongoDB" } }[db?.engine] || null;
  const cust = encodeURIComponent(db?.customer || "");
  // runshore-monitor-neutral: the details describe every tool the database is registered with, not PMM alone.
  const reg = new Set(collectors.filter((c) => c.status === "registered").map((c) => c.tool));
  const regNames = collectors.filter((c) => c.status === "registered").map((c) => c.label);
  const pmmAgents = Array.isArray(state?.agents) ? state.agents : [];
  const colTotal = pmmAgents.length + [...reg].filter((t) => t !== "pmm").length;
  const colRunning = pmmAgents.filter((a) => a.status === "Running").length + [...reg].filter((t) => t !== "pmm").length;
  const splunkIndex = `${db?.owner === "runshore" ? "demo" : db?.owner === "inhouse" ? "inhouse" : "customer"}_db_metrics`;
  const splunkBase = (splunkUI || "http://localhost:18000/").replace(/\/+$/, "");
  const dbAddress = db?.address || (db?.host && db?.port ? `${db.host}:${db.port}` : selected);
  // runshore-web-open-v1: starts Splunk's port forward first (like Open PMM); errors show here
  const openSplunk = () => openSplunkPage(`${splunkBase}/en-GB/app/search/search?earliest=-60m&latest=now&q=${encodeURIComponent(`| mstats avg(_value) as value where index=${splunkIndex} AND metric_name="*" AND runshore_database="${selected}" by metric_name span=1m`)}`).catch((error) => setMessage(error.message));
  // New Relic names a database's entities by its address; the entity search opens filtered to it.
  const openNewRelic = () => window.open(`https://one.eu.newrelic.com/nr1-core?filters=${encodeURIComponent(`(name LIKE '${dbAddress}')`)}`, "_blank", "noopener");
  const agents = state?.agents || [];
  const running = agents.filter((a) => a.status === "Running").length;
  const panel = styles?.panel || {};

  return (
    <div style={{ display: "flex", flexDirection: "column", gap: "16px" }}>
      <section style={{ ...panel, padding: "12px", flexDirection: "row", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
        <label style={{ display: "flex", alignItems: "center", gap: "8px", fontSize: "11px", color: "#A4AAB3" }}>
          Database
          <select
            style={{ ...(styles?.formSelect || {}), width: "260px" }}
            value={selected}
            onChange={(e) => {
              const value = e.target.value;
              setSelected(value);
              setState(null); setCollectors([]); setChecks([]); setMessage("");
              if (value === "__all__") checkAll(databases);
              else { setAllResults([]); check(value); }
            }}
          >
            {databases.length === 0 && <option value="">None yet: add one under Databases</option>}
            {databases.length > 0 && <option value="__all__">All databases ({databases.length})</option>}
            {databases.map((d) => <option key={d.name} value={d.name}>{dbOptionLabel(d)}</option>)}
          </select>
        </label>
        {selected !== "__all__" && <ContextBadge db={databases.find((d) => d.name === selected)} />}
        <button
          type="button"
          style={btnMain}
          disabled={busy || (selected === "__all__" ? databases.length === 0 : !selected)}
          onClick={() => selected === "__all__" ? checkAll(databases) : check(selected)}
        >
          {busy ? "Checking..." : selected === "__all__" ? "Check all databases" : "Check monitoring"}
        </button>
        {selected !== "__all__" && dash && (collectors.length === 0 || reg.has("pmm")) && <>
          <button type="button" style={btn} disabled={!selected} onClick={() => open(`/graph/d/${dash.uid}/${dash.uid}?var-service_name=${svc}`)}>Open {dash.label} dashboard</button>
          <button type="button" style={btn} disabled={!selected} onClick={() => open(`/pmm-ui/graph/d/pmm-qan/pmm-query-analytics?var-environment=${db?.owner === "runshore" ? "demo" : "customer"}&var-service_name=${svc}&var-customer=${cust}`)}>Open Query Analytics</button>
        </>}
        {selected !== "__all__" && reg.has("newrelic") && <button type="button" style={btn} onClick={openNewRelic}>Open New Relic</button>}
        {selected !== "__all__" && reg.has("splunk") && <button type="button" style={btn} onClick={openSplunk}>Open Splunk</button>}
        <span style={{ color: "#A4AAB3", fontSize: "11px" }}>Asks the monitoring tools only. The database is not touched.</span>
      </section>

      {selected === "__all__" && message && (
        <section style={{ ...panel, padding: "10px 12px", color: notice ? "#C9CED5" : "#F28B82", fontSize: "11px" }}>
          {message}
        </section>
      )}

      {selected === "__all__" && databases.length > 0 && (
        <CollapsibleSection id="monitor.overview" style={panel}>
          <div style={styles?.panelHeader || {}}>
            <h3 style={styles?.panelTitle || {}}>Database observability overview</h3>
            <span style={{ color: "#A4AAB3", fontSize: "11px" }}>
              {busy ? "Checking database targets..." : `${allResults.length} of ${databases.length} database targets checked`}
            </span>
          </div>
          <div style={{ overflowX: "auto" }}>
            <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "11px", minWidth: "720px" }}>
              <thead>
                <tr style={{ color: "#A4AAB3", textAlign: "left" }}>
                  {["Database", "Engine", "Monitoring", "Registered tools", "Collectors", "Last collected", "Details"].map((heading) => (
                    <th key={heading} style={{ padding: "8px 12px", fontWeight: 500 }}>{heading}</th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {databases.map((target) => {
                  const result = allResults.find((item) => item.name === target.name);
                  const targetCollectors = result?.collectors || [];
                  const registeredTools = targetCollectors.filter((item) => item.status === "registered");
                  const targetAgents = targetCollectors.reduce((count, item) => count + (Array.isArray(item.agents) ? item.agents.length : 0), 0);
                  const targetRunning = targetCollectors.reduce((count, item) => count + (Array.isArray(item.agents) ? item.agents.filter((agent) => agent.status === "Running").length : 0), 0);
                  const monitor = result?.monitor;
                  // runshore-monitor-all: PMM reports up/down; New Relic only reports that its collector is in place.
                  const usableTools = targetCollectors.filter((item) => item.status !== "not_supported" && item.status !== "not_connected");
                  const upLabel = monitor?.up === 1 ? "Up" : monitor?.up === 0 ? "Down" : registeredTools.length ? "Registered" : "No data";
                  const upColor = monitor?.up === 1 || (monitor?.up == null && registeredTools.length) ? "#56D364" : monitor?.up === 0 ? "#F28B82" : "#E3B341";
                  return (
                    <tr key={target.name} style={{ borderTop: "1px solid #313742" }}>
                      <td style={{ padding: "9px 12px", fontWeight: 500 }}>{target.name}</td>
                      <td style={{ padding: "9px 12px", color: "#C9CED5" }}>{target.engine}</td>
                      <td style={{ padding: "9px 12px", color: result?.message ? (result.notice ? "#E3B341" : "#F28B82") : upColor }}>
                        {result ? (result.message ? (result.notice ? "Not available yet" : "Check failed") : upLabel) : "Waiting"}
                      </td>
                      <td style={{ padding: "9px 12px" }}>
                        {result ? `${registeredTools.length}/${usableTools.length}${registeredTools.length ? ` · ${registeredTools.map((item) => item.label).join(", ")}` : ""}` : "-"}
                      </td>
                      <td style={{ padding: "9px 12px" }}>
                        {result ? (targetAgents ? `${targetRunning}/${targetAgents} running` : "-") : "-"}
                      </td>
                      <td style={{ padding: "9px 12px", color: "#A4AAB3" }}>
                        {clock(monitor?.last_sample)}
                      </td>
                      <td style={{ padding: "9px 12px" }}>
                        <button
                          type="button"
                          style={btn}
                          disabled={busy && !result}
                          onClick={() => {
                            setSelected(target.name);
                            setState(null); setCollectors([]); setChecks([]); setMessage("");
                            check(target.name);
                          }}
                        >
                          Details
                        </button>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
          {allResults.some((item) => item.message) && (
            <div style={{ padding: "8px 12px", fontSize: "10px", color: "#A4AAB3" }}>
              Some checks are not yet available. Select Details for the individual response and diagnostic checks.
            </div>
          )}
        </CollapsibleSection>
      )}

      {selected !== "__all__" && (message || checks.length > 0) && (
        <section style={{ ...panel, padding: "10px 12px", ...mono, fontSize: "11px", lineHeight: 1.9 }}>
          {checks.map((line, i) => (
            <div key={i}><span style={{ color: line.status === "PASS" ? "#56D364" : line.status === "WARN" ? "#E3B341" : "#F28B82" }}>{line.status}</span>{"  "}{line.text}</div>
          ))}
          {message && <div style={{ color: notice ? "#C9CED5" : "#F28B82", fontFamily: "var(--font-sans)" }}>{message}</div>}
        </section>
      )}

      {selected !== "__all__" && collectors.length > 0 && (
        <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(170px, 1fr))", gap: "12px" }}>
          {[
            ["Registered with", regNames.length ? regNames.join(", ") : "No tool", regNames.length ? "#56D364" : "#F28B82"],
            ["Collectors running", colTotal ? `${colRunning} of ${colTotal}` : "-", colTotal && colRunning === colTotal ? "#56D364" : "#E3B341", "across every registered tool"],
            ["Database up", state?.up === 1 ? "Up" : state?.up === 0 ? "Down" : regNames.length ? "Reporting" : "No data yet",
              state?.up === 0 ? "#F28B82" : state?.up === 1 || regNames.length ? "#56D364" : "#E3B341",
              state?.up === 1 || state?.up === 0 ? "according to PMM" : regNames.length ? "collectors in place; New Relic and Splunk hold the readings" : ""],
            ["Last collected", state?.last_sample ? clock(state.last_sample) : "-", state?.sample_age_s > 120 ? "#E3B341" : "#F3F6FA",
              state?.last_sample ? `by PMM, ${sampleAge(state)}; checked at ${clock(state.checked_at)}` : "New Relic and Splunk: see their own views"],
          ].map(([label, value, color, note]) => (
            <div key={label} style={card}>
              <div style={{ fontSize: "11px", color: "#A4AAB3" }}>{label}</div>
              <div style={{ fontSize: "16px", fontWeight: 500, marginTop: "4px", color }}>{value}</div>
              {note && <div style={{ fontSize: "10px", color: "#A4AAB3", marginTop: "2px" }}>{note}</div>}
            </div>
          ))}
        </div>
      )}

      {selected && selected !== "__all__" && (
        <CollapsibleSection id="monitor.collector" style={panel}>
          <div style={styles?.panelHeader || {}}>
            <h3 style={styles?.panelTitle || {}}>Collector</h3>
            <span style={{ color: "#A4AAB3", fontSize: "11px" }}>Where RunShore sends this database's monitoring{state && state.checked_at ? `, checked at ${clock(state.checked_at)}` : ""}</span>
          </div>
          {collectors.length === 0 ? (
            <div style={{ padding: "10px 12px", fontSize: "11px", color: "#A4AAB3" }}>{busy ? "Checking..." : "Press Check monitoring."}</div>
          ) : (
            <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "11px" }}>
              <tbody>
                {collectors.map((c) => {
                  const [word, color] = COLLECTOR_STATUS[c.status] || [c.status, "#A4AAB3"];
                  const cell = { padding: "7px 12px", borderTop: "1px solid #313742" };
                  return [
                    <tr key={c.tool}>
                      <td style={{ ...cell, fontWeight: 500 }}>{c.label}</td>
                      <td style={{ ...cell, color, whiteSpace: "nowrap" }}>{word}</td>
                      <td style={{ ...cell, color: "#A4AAB3" }}>{c.detail || ""}</td>
                    </tr>,
                    ...(Array.isArray(c.agents) ? c.agents : []).map((a) => (
                      <tr key={`${c.tool}-${a.type}`}>
                        <td style={{ ...cell, paddingLeft: "28px", ...mono, color: "#C9CED5" }}>{a.type}</td>
                        <td style={{ ...cell, color: a.status === "Running" ? "#56D364" : "#E3B341", whiteSpace: "nowrap" }}>{a.status}</td>
                        <td style={{ ...cell, color: "#A4AAB3" }}>{c.label} collector; reads the database with the read-only account</td>
                      </tr>
                    )),
                  ];
                })}
              </tbody>
            </table>
          )}
        </CollapsibleSection>
      )}
      <div style={{ ...card, fontSize: "11px", color: "#A4AAB3", lineHeight: 1.6 }}>
        {selected === "__all__"
          ? "The overview checks every database in the selected operating context. Select Details to inspect an individual database and open its supported dashboards."
          : `Open buttons, one per registered tool: PMM at https://127.0.0.1:18443 (RunShore starts the port forward), New Relic (its entities named ${dbAddress}), Splunk at ${splunkBase} (a search for this database in ${splunkIndex}). Every tool separates databases by labels: owner=${db?.owner === "runshore" ? "demo" : db?.owner || "customer"}, customer=${db?.customer || "-"}, database=${selected}.${db?.engine === "sybase" ? " PMM does not support SAP ASE." : ""}`
        }
      </div>
    </div>
  );
}
