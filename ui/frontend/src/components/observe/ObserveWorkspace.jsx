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
import { DEMO_ONLY_VIEWS, OBSERVE_VIEWS, INHOUSE_ONLY_VIEWS } from "./observeMode";
import { CONTEXTS } from "./dbContext";
import { SIDE_WIDTH } from "../shared/layout";
import { DEPTH_CSS } from "../shared/workspaceDepth"; // runshore-depth
import InhouseImportPanel from "../inhouse/InhouseImportPanel"; // runshore-inhouse-ui
import { setObserveWorkspace } from "./observeApi";

const MENU = {
  connect: { label: "Databases", live: "Add, test and register customer databases", demo: "Databases RunShore deployed", inhouse: "Add, test and register Inhouse databases" },
  import: { label: "Import", live: "Restore customer dumps", demo: "", inhouse: "Restore customer dumps into RunShore" },
  discover: { label: "Discover", live: "What the database holds", demo: "What the database holds" },
  activity: { label: "Activity", live: "What the application runs", demo: "What the application runs" },
  assess: { label: "Assess", live: "The assessment report", demo: "The assessment report" },
  monitor: { label: "Monitor", live: "Customer observability and dashboards", demo: "Observability across demo databases", inhouse: "Inhouse observability and dashboards" },
  workload: { label: "Workload", live: "DEMO only", demo: "Generate load, then read the insights" },
  failover: { label: "Failover / PITR", live: "DEMO only", demo: "Failover, recovery and replication tests" },
};

export default function ObserveWorkspace({ styles, world, view, onViewChange, onWorldChange, demoView, onRegistrationAction, onToolAction, isToolRunning, liveHeaderActions = null, liveBelow = null, liveOnResult = null }) {
  const live = world !== "demo";
  // runshore-inhouse-ui: INHOUSE uses the same frame as CUSTOMER, with its own menu, colour, owner and API scope.
  const inhouse = world === "inhouse";
  const ctx = CONTEXTS[inhouse ? "INHOUSE" : live ? "LIVE" : "DEMO"];
  setObserveWorkspace(inhouse ? "inhouse" : live ? "customer" : "demo");
  const VIEWS = inhouse ? ["connect", ...INHOUSE_ONLY_VIEWS, ...OBSERVE_VIEWS.filter((v) => v !== "connect")] : OBSERVE_VIEWS;
  const current = VIEWS.includes(view) ? view : "connect";
  // DEMO actions for this menu item (from App), shown under the shared panel.
  // runshore-relocate-status-v1: computed below, after `shared` exists.
  const locked = live && DEMO_ONLY_VIEWS.includes(current);
  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};
  const btn = { height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A", background: "#272C36", color: "#E3E7EC", fontSize: "11px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)" };
  // runshore-registration-v1: the Registration panel needs the shared pipeline callback in every workspace.
  const shared = current === "import" ? (
    <div style={{ display: "flex", flexDirection: "column", gap: "16px", minWidth: 0 }}>
      <InhouseImportPanel styles={styles} embedded />
      {live ? liveBelow : null}
    </div>
  )
    : current === "connect" ? <CustomerDatabasesPanel workspace={inhouse ? "inhouse" : live ? "customer" : "demo"} styles={styles} onDemoRegistrationAction={onRegistrationAction} onToolAction={onToolAction} isToolRunning={isToolRunning} headerActions={live ? liveHeaderActions : null} below={live ? liveBelow : null} onResult={live ? liveOnResult : null} />
    : current === "discover" ? <DiscoverPanel styles={styles} />
    : current === "activity" ? <ActivityPanel styles={styles} />
    : current === "assess" ? <AssessPanel styles={styles} />
    : current === "monitor" ? <MonitorPanel styles={styles} />
    : null;
  // DEMO actions for this menu item (from App). App may place the shared panel itself
  // (DEMO Databases: three columns), returning { embedsShared: true, node }.
  const demoRaw = !live && demoView ? demoView(current, shared) : null;
  const embeds = Boolean(demoRaw && demoRaw.embedsShared);
  const demoExtra = embeds ? demoRaw.node : demoRaw;
  // Activity fills the screen in CUSTOMER; inside the DEMO three-column layout it flows normally.
  const fullHeight = current === "activity" && !embeds;
  const grows = false; // runshore-customer-feed: page ends level with the menu again (results go to the feed)

  return (
    <div
      className={fullHeight ? "runshore-activity-workspace" : undefined}
      style={{
        display: "flex", gap: "24px", alignItems: "stretch", width: "100%",
        flexWrap: "nowrap", padding: "0 11px", boxSizing: "border-box",
        minWidth: 0,
        ...(fullHeight ? { height: "calc(100svh - 190px)", minHeight: "420px", overflow: "hidden" } : {}),
      }}
    >
      <nav aria-label={`${live ? "LIVE" : "DEMO"} menu`} style={{ flex: `0 0 ${SIDE_WIDTH}px`, width: `${SIDE_WIDTH}px`, minWidth: `${SIDE_WIDTH}px`, maxWidth: `${SIDE_WIDTH}px`, display: "flex", flexDirection: "column", gap: "6px", minHeight: 0, overflowY: fullHeight ? "auto" : "visible" }}>
        {/* runshore-menu-no-label: no workspace label here -- the menu's colour shows the workspace, and
            the menu's first card lines up with the first panel on the right. */}
        {VIEWS.map((id) => {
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
                fontFamily: "var(--font-sans)", fontSize: "11px",
              }}
            >
              <div style={{ fontWeight: 500, fontSize: "12px" }}>{MENU[id].label}{lock ? " (locked)" : ""}</div>
              <div style={{ color: lock ? "#6B7280" : "#A4AAB3", marginTop: "2px" }}>{inhouse ? (MENU[id].inhouse || MENU[id].live) : live ? MENU[id].live : MENU[id].demo}</div>
            </button>
          );
        })}
        <div style={{ flex: "1 1 auto", marginTop: "8px", padding: "8px 10px", border: "1px solid #313742", borderRadius: "6px", color: "#A4AAB3", fontSize: "11px", lineHeight: 1.6 }}>
          {live
            ? (inhouse ? "RunShore-owned copies restored from customer dumps. The customer's own databases are never touched." : "Customer-owned databases. RunShore does not deploy, load, fail over or destroy customer databases.")
            : "RunShore demo environments. Every action is available here: deploy, workload, failover / PITR, assess, monitor."}
        </div>
      </nav>

      <style>{DEPTH_CSS}</style>
      {/* runshore-depth: everything beside the menu ends level with the bottom of the menu (Activity in CUSTOMER keeps its full-screen layout) */}
      <div className={fullHeight || grows ? undefined : "rs-depth-area"} style={fullHeight ? { flex: "1 1 0", minWidth: 0, minHeight: 0, height: "100%", overflow: "hidden" } : undefined}>
        <div className={fullHeight || grows ? undefined : "rs-depth-fill"} style={fullHeight ? { height: "100%" } : undefined}>
        {locked ? (
          <section style={panel}>
            <div style={header}>
              <h3 style={title}>{MENU[current].label}</h3>
              <span style={{ color: "#A4AAB3", fontSize: "11px" }}>DEMO only</span>
            </div>
            <div style={{ padding: "14px 12px", color: "#C9CED5", fontSize: "11px", lineHeight: 1.8 }}>
              <p style={{ margin: "0 0 10px" }}>{MENU[current].label} changes databases, so it is only available for RunShore's own demo databases.</p>
              <button type="button" style={btn} onClick={() => onWorldChange && onWorldChange("build", current)}>Open in DEMO</button>
            </div>
          </section>
        ) : (
          <div className="rs-depth-stack" style={{ display: "flex", flexDirection: "column", gap: "16px", minWidth: 0, minHeight: 0, height: fullHeight ? "100%" : "auto", overflow: fullHeight ? "hidden" : "visible" }}>
            {embeds ? null : shared}
            {demoExtra}
            {/* The live panel is no longer shown here (it was switched off with `false`). Notes kept: | runshore-customer-scroll-all-v2: the tab panel is on Databases only | runshore-customer-scroll-all: Activity has its own full-height layout | runshore-customer-tabs: Databases puts it in the table column */}
          </div>
        )}
        </div>
      </div>
    </div>
  );
}
