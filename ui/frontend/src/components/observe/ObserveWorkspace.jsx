// dbplat-observe-workspace: one layout for both worlds.
//   LIVE -- the customer's databases, read only (green).
//   DEMO -- databases RunShore deployed itself (amber).
// Same menu and the same panels in both. Workload and Failover / PITR are DEMO only and
// shown locked in LIVE. In DEMO each menu item also shows its own actions (demoView), so
// there is no separate Environment screen: Databases deploys and destroys, Workload starts
// and stops load, Failover / PITR tests failover, recovery and replication, Assess runs the
// recovery assessment, Monitor deploys the observability tools.
import CustomerDatabasesPanel from "./CustomerDatabasesPanel";
import DiscoverPanel from "./DiscoverPanel";
import ActivityPanel from "./ActivityPanel";
import AssessPanel from "./AssessPanel";
import MonitorPanel from "./MonitorPanel";
import { DEMO_ONLY_VIEWS, OBSERVE_VIEWS } from "./observeMode";
import { CONTEXTS } from "./dbContext";
import { useState } from "react";

const MENU = {
  connect: { label: "Databases", live: "Add, test and register customer databases", demo: "Databases RunShore deployed" },
  discover: { label: "Discover", live: "What the database holds", demo: "What the database holds" },
  activity: { label: "Activity", live: "What the application runs", demo: "What the application runs" },
  assess: { label: "Assess", live: "The assessment report", demo: "The assessment report" },
  monitor: { label: "Monitor", live: "PMM dashboards for this customer", demo: "PMM dashboards" },
  workload: { label: "Workload", live: "DEMO only", demo: "Generate load, then read the insights" },
  failover: { label: "Failover / PITR", live: "DEMO only", demo: "Failover, recovery and replication tests" },
};

export default function ObserveWorkspace({ styles, world, view, onViewChange, onWorldChange, demoView }) {
  const live = world !== "demo";
  const ctx = CONTEXTS[live ? "LIVE" : "DEMO"];
  const current = OBSERVE_VIEWS.includes(view) ? view : "connect";
  // A box under the menu that a screen may fill (Monitor puts its PMM collectors and note there).
  const [navSlot, setNavSlot] = useState(null);
  // DEMO actions for this menu item (from App), shown under the shared panel.
  const demoExtra = !live && demoView ? demoView(current) : null;
  const locked = live && DEMO_ONLY_VIEWS.includes(current);
  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};
  const btn = { height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A", background: "#272C36", color: "#E3E7EC", fontSize: "12px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)" };
  const shared = current === "connect" ? <CustomerDatabasesPanel styles={styles} />
    : current === "discover" ? <DiscoverPanel styles={styles} />
    : current === "activity" ? <ActivityPanel styles={styles} />
    : current === "assess" ? <AssessPanel styles={styles} />
    : current === "monitor" ? <MonitorPanel styles={styles} navSlot={navSlot} />
    : null;

  return (
    <div style={{ display: "flex", gap: "24px", alignItems: "flex-start", width: "100%", flexWrap: "wrap", padding: "0 11px", boxSizing: "border-box" }}>
      <nav aria-label={`${live ? "LIVE" : "DEMO"} menu`} style={{ flex: "1 1 200px", maxWidth: "240px", display: "flex", flexDirection: "column", gap: "6px" }}>
        <div style={{ fontSize: "12px", letterSpacing: "0.08em", textTransform: "uppercase", color: ctx.fg, padding: "0 4px 4px" }}>
          {live ? "LIVE · customer" : "DEMO · RunShore"}
        </div>
        {OBSERVE_VIEWS.map((id) => {
          const on = id === current;
          const lock = live && DEMO_ONLY_VIEWS.includes(id);
          return (
            <button
              key={id}
              type="button"
              aria-current={on ? "page" : undefined}
              onClick={() => onViewChange(id)}
              style={{
                textAlign: "left", padding: "9px 12px", borderRadius: "6px", cursor: "pointer",
                border: `1px solid ${on ? ctx.border : "#313742"}`,
                background: on ? ctx.bg : "#22252F",
                color: lock ? "#6B7280" : on ? ctx.fg : "#E3E7EC",
                fontFamily: "var(--font-sans)", fontSize: "12px",
              }}
            >
              <div style={{ fontWeight: 600, textTransform: "uppercase", letterSpacing: "0.06em" }}>{MENU[id].label}{lock ? " (locked)" : ""}</div>
              <div style={{ color: lock ? "#6B7280" : "#A4AAB3", marginTop: "2px" }}>{live ? MENU[id].live : MENU[id].demo}</div>
            </button>
          );
        })}
        <div style={{ marginTop: "8px", padding: "8px 10px", border: "1px solid #313742", borderRadius: "6px", color: "#A4AAB3", fontSize: "12px", lineHeight: 1.6 }}>
          {live
            ? "Read only. RunShore never changes customer databases: no deploy, workload, failover or destroy."
            : "RunShore's own databases. Safe to change: deploy, load, fail over and destroy."}
        </div>
        <div ref={setNavSlot} style={{ display: "flex", flexDirection: "column", gap: "6px" }} />
      </nav>

      <div style={{ flex: "999 1 560px", minWidth: 0 }}>
        {locked ? (
          <section style={panel}>
            <div style={header}>
              <h3 style={title}>{MENU[current].label}</h3>
              <span style={{ color: "#A4AAB3", fontSize: "12px" }}>DEMO only</span>
            </div>
            <div style={{ padding: "14px 12px", color: "#C9CED5", fontSize: "12px", lineHeight: 1.8 }}>
              <p style={{ margin: "0 0 10px" }}>{MENU[current].label} changes databases, so it is only available for RunShore's own demo databases.</p>
              <button type="button" style={btn} onClick={() => onWorldChange && onWorldChange("build", current)}>Open in DEMO</button>
            </div>
          </section>
        ) : (
          <div style={{ display: "flex", flexDirection: "column", gap: "16px" }}>
            {shared}
            {demoExtra}
          </div>
        )}
      </div>
    </div>
  );
}
