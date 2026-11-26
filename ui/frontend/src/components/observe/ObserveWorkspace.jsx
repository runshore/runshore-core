// dbplat-observe-workspace: the "Customer Integration" operating mode (internal id observe): customer-owned databases.
// Menu: Connect, Discover, Activity, Assess, Monitor. There is no Deploy,
// Workload or Destroy here: RunShore never writes to customer databases.
import CustomerDatabasesPanel from "./CustomerDatabasesPanel";
import DiscoverPanel from "./DiscoverPanel";
import ActivityPanel from "./ActivityPanel";
import AssessPanel from "./AssessPanel";
import MonitorPanel from "./MonitorPanel";
import { OBSERVE_VIEWS } from "./observeMode";

const MENU = {
  connect: { label: "Connect", hint: "Add, test and register customer databases" },
  discover: { label: "Discover", hint: "What the database holds" },
  activity: { label: "Activity", hint: "What the application runs" },
  assess: { label: "Assess", hint: "The assessment report" },
  monitor: { label: "Monitor", hint: "PMM dashboards for this customer" },
};

const COMING = {
  discover: [
    "Version, settings, schemas, tables, sizes, row estimates, indexes, users and grants.",
    "Read from the system catalogues with the read-only account, so it works on any database without knowing its tables.",
  ],
  activity: [
    "Most frequent and slowest queries, run counts, total and average time, rows read against rows returned, index use.",
    "Read from the statistics the engine already keeps (performance_schema, pg_stat_statements, the MongoDB profiler, Sybase MDA tables). RunShore never generates load here.",
  ],
  assess: [
    "Summary page, findings with evidence and recommendations, workload profile, what could not be seen, and the exact read-only queries RunShore ran.",
    "Built from Discover, Activity and the customer questionnaire.",
  ],
  monitor: [
    "PMM dashboards filtered to environment=customer and the selected customer.",
    "Sybase ASE is shown as not supported by PMM.",
  ],
};

export default function ObserveWorkspace({ styles, view, onViewChange }) {
  const current = OBSERVE_VIEWS.includes(view) ? view : "connect";
  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};

  return (
    <div style={{ display: "flex", gap: "24px", alignItems: "flex-start", width: "100%", flexWrap: "wrap" }}>
      <nav aria-label="Customer Integration menu" style={{ flex: "1 1 200px", maxWidth: "240px", display: "flex", flexDirection: "column", gap: "6px" }}>
        <div style={{ fontSize: "12px", letterSpacing: "0.08em", textTransform: "uppercase", color: "#A4AAB3", padding: "0 4px 4px" }}>
          Customer Integration
        </div>
        {OBSERVE_VIEWS.map((id) => {
          const on = id === current;
          return (
            <button
              key={id}
              type="button"
              aria-current={on ? "page" : undefined}
              onClick={() => onViewChange(id)}
              style={{
                textAlign: "left", padding: "9px 12px", borderRadius: "6px", cursor: "pointer",
                border: `1px solid ${on ? "#2E4A66" : "#313742"}`,
                background: on ? "#1F2A3A" : "#22252F",
                color: on ? "#79B8FF" : "#E3E7EC",
                fontFamily: "var(--font-sans)", fontSize: "12px",
              }}
            >
              <div style={{ fontWeight: 600, textTransform: "uppercase", letterSpacing: "0.06em" }}>{MENU[id].label}</div>
              <div style={{ color: "#A4AAB3", marginTop: "2px" }}>{MENU[id].hint}</div>
            </button>
          );
        })}
        <div style={{ marginTop: "8px", padding: "8px 10px", border: "1px solid #313742", borderRadius: "6px", color: "#A4AAB3", fontSize: "12px", lineHeight: 1.6 }}>
          Read-only. No deploy, workload or destroy for customer databases.
        </div>
      </nav>

      <div style={{ flex: "999 1 560px", minWidth: 0 }}>
        {current === "connect" ? (
          <CustomerDatabasesPanel styles={styles} />
        ) : current === "discover" ? (
          <DiscoverPanel styles={styles} />
        ) : current === "activity" ? (
          <ActivityPanel styles={styles} />
        ) : current === "assess" ? (
          <AssessPanel styles={styles} />
        ) : current === "monitor" ? (
          <MonitorPanel styles={styles} />
        ) : (
          <section style={panel}>
            <div style={header}>
              <h3 style={title}>{MENU[current].label}</h3>
              <span style={{ color: "#A4AAB3", fontSize: "12px" }}>Coming next</span>
            </div>
            <div style={{ padding: "14px 12px", color: "#C9CED5", fontSize: "12px", lineHeight: 1.8 }}>
              {COMING[current].map((line) => <p key={line} style={{ margin: "0 0 8px" }}>{line}</p>)}
              <p style={{ margin: 0, color: "#A4AAB3" }}>Add and register a database under Connect first.</p>
            </div>
          </section>
        )}
      </div>
    </div>
  );
}
