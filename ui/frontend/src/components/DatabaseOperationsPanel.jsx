import PanelSelect from "./shared/PanelSelect"; // runshore-panel-select
import { displayName, sentenceCase } from "./shared/displayText"; // runshore-sentence-case
import CollapsibleSection from "./shared/CollapsibleSection"; // runshore-collapse-panels
import React, { useState } from "react";
import usePlatform from "../hooks/usePlatform";
import { inProgressLabel } from "./operationProgress"; // dbplat-in-progress-label
import { useDeployFailed, deployStateText } from "./deployOutcome"; // runshore-deploy-state-v1
import { databaseRunsOn, LOCAL_ONLY_NOTE } from "../hooks/scopeSupport"; // dbplat-sybase-local-only
import DiagnosticsFindModal from "./DiagnosticsFindModal";
import { getDatabaseWorkloadStatus } from "../context/platformReducer";

// One text size for every control in this panel, taken from the shared scale
// in styles/tokens.css (--text-sm = 11px) so it matches Platform Status.
const PANEL_TEXT = "var(--text-sm, 11px)";

const DATABASE_OPTIONS = [
  "POSTGRESQL",
  "MONGODB",
  "MYSQL",
  "SYBASE",
];

const OPERATION_GROUPS = [
  {
    // One toggle button: green Deploy while the database is not deployed,
    // red Destroy while it is (see controlsFor in the component).
    key: "operation",
    label: "Operation",
    title: "Deploy or destroy the selected database",
    toggle: true,
    controls: [
      { label: "Deploy", action: "DEPLOY", tone: "start", title: "Deploy the database" },
      { label: "Destroy", action: "DESTROY", tone: "stop", title: "Destroy the deployed database" },
    ],
  },

  {
    // One toggle button: green Start while the workload is stopped, red Stop
    // while it is running (see controlsFor in the component).
    key: "workload",
    label: "Workload",
    title: "Start or stop the database workload",
    toggle: true,
    controls: [
      { label: "Start", action: "START WORKLOAD", tone: "start", title: "Start the workload" },
      { label: "Stop", action: "STOP WORKLOAD", tone: "stop", title: "Stop the running workload" },
    ],
  },
  {
    // Assessment runs to completion and is not user-cancellable.
    // Do not expose a STOP control unless a real cancellation capability exists.
    key: "assessment",
    label: "Assessment",
    title: "Run the database recovery and point-in-time assessment",
    controls: [{ label: "Start", action: "ASSESSMENT", tone: "start" }],
  },
  {
    // dbplat-insights: a read-only report of the last workload run -- throughput,
    // resilience under load (tests during the workload) and what each monitoring
    // tool saw. Allowed while a workload runs; saved under runtime/evidence/insights.
    key: "insights",
    label: "Insights",
    title: "Open the read-only workload insights report",
    controls: [
      {
        label: "Report",
        action: "INSIGHTS",
        tone: "start",
        title: "Insights: the last workload, resilience under load and what New Relic, PMM and Splunk saw (read-only, saved as evidence)",
      },
    ],
  },
  {
    // HA is built into every cluster (CNPG, PXC, PSMDB replica set); there is
    // nothing to start/stop. Failover TESTS it. Guarded to Kubernetes
    // scope + MySQL/PostgreSQL/MongoDB.
    key: "ha-test",
    label: "Failover",
    title: "Run a high-availability failover test",
    controls: [
      {
        label: "Failover",
        action: "FAILOVER",
        tone: "start",
        title: "Run an HA failover test (Kubernetes, AWS, Azure, GCP; MySQL, PostgreSQL, MongoDB)",
      },
    ],
  },
  {
    // Full-cluster-crash recovery (e.g. after minikube was shut down).
    // Kubernetes-family scopes, every database; guarded in useActionGuards.
    key: "recovery",
    label: "Recovery",
    title: "Recover the database after a crash",
    controls: [
      {
        label: "Recover",
        action: "RECOVER",
        tone: "start",
        title: "Recover the database after a crash -- does nothing if it is healthy (Kubernetes scopes)",
      },
    ],
  },
  {
    // Replication is a TEST (like HA TEST): proves writes on the primary
    // reach a replica, then leaves nothing running. Nothing to start/stop.
    key: "replication",
    label: "Replication",
    title: "Run a database replication test",
    supportedDatabases: ["MYSQL", "POSTGRESQL", "MONGODB"],
    controls: [
      {
        label: "Test",
        action: "DEPLOY REPLICA",
        tone: "start",
        supportedDatabases: ["MYSQL", "POSTGRESQL", "MONGODB"],
        title: "Run a replication test (Kubernetes, AWS, Azure, GCP; MySQL, PostgreSQL, MongoDB)",
      },
    ],
  },
];

const operationButtonStyle = (styles, tone, disabled, active) => ({
  ...styles.btnPrimary, flex:1, minHeight:"26px", padding:"4px 5px", margin:0,
  fontFamily:'var(--font-sans)', fontSize:PANEL_TEXT, fontWeight:400,
  lineHeight:"1.25", letterSpacing:"0.005em", textTransform:"none", whiteSpace:"nowrap", textAlign:"center",
  color:tone === "stop" ? "#F0B1B1" : "#FFFFFF",
  backgroundColor:tone === "stop" ? "#383C40" : "#246B52",
  border:tone === "stop" ? "1px solid #C66A6A" : "1px solid #347D63", borderRadius:"4px",
  ...(active ? {backgroundColor:tone === "stop" ? "#493237" : "#2B8061",color:"#FFFFFF",
    boxShadow:tone === "stop" ? "0 0 0 1px rgba(198,106,106,.28)" : "0 0 0 1px rgba(50,168,121,.28)",
    animation:"database-operation-pulse 1.2s ease-in-out infinite",cursor:"wait",opacity:1}
    : disabled ? styles.btnDisabled : {}),
});

if (
  typeof document !== "undefined" &&
  !document.getElementById("database-operation-pulse-style")
) {
  const style = document.createElement("style");
  style.id = "database-operation-pulse-style";
  style.textContent = `
    @keyframes database-operation-pulse {
      0%, 100% {
        transform: scale(1);
        filter: brightness(1);
      }
      50% {
        transform: scale(1.025);
        filter: brightness(1.12);
      }
    }
  `;
  document.head.appendChild(style);
}

export default function DatabaseOperationsPanel({
  styles,
  isDatabaseActionBlocked,
  handleDatabaseExecution,
  pipelineStatus,
  diagnosticsAvailable = false,
  diagnosticsOutput = "",
  selectedDBDeployed = false,
  selectedDBDeployState = null, // runshore-deploy-state-v1: NONE | STARTING | READY | ERROR
  // DEMO menu items show only their own groups, already open (e.g. Workload: ["workload", "insights"]).
  // Without groups the panel shows every group as an accordion (one open at a time).
  groups = null,
  title = "Database",
  // runshore-consistent-demo-v1: a page-actions panel acts on the database chosen in
  // Deployments, so it hides its own drop-down (one database drop-down per page).
  showSelect = true,
}) {
  const { state, dispatch } = usePlatform();

  const selectedDB = state.database.selected;
  const deployFailed = useDeployFailed(selectedDB); // runshore-deploy-state-v1
  const selectedLocalOnly = !databaseRunsOn(selectedDB, state.scope);
  // Same value App.jsx and Platform Status use, so a reload or a workload
  // started elsewhere shows the right colour.
  const workloadRunning =
    getDatabaseWorkloadStatus(state.workload, selectedDB) === "RUNNING";
  const [diagnosticsFindOpen, setDiagnosticsFindOpen] = useState(false);
  // Only one action group is expanded at a time; all groups start closed.
  const [openGroup, setOpenGroup] = useState(null);

  // Highlight only the button THIS panel clicked, and only while the
  // pipeline it started is running. pipelineStatus is global, so without
  // this an observability run would highlight the database's default action.
  const pipelineRunning =
    String(pipelineStatus || "").toUpperCase() === "RUNNING";
  const [clickedAction, setClickedAction] = useState(null);
  const [wasRunning, setWasRunning] = useState(pipelineRunning);
  if (wasRunning !== pipelineRunning) {
    setWasRunning(pipelineRunning);
    if (!pipelineRunning) {
      setClickedAction(null);
    }
  }

  const activeOperation =
    pipelineRunning && clickedAction
      ? String(clickedAction).toUpperCase()
      : "";

  const toggleOn = {
    operation: Boolean(selectedDBDeployed),
    workload: workloadRunning,
  };

  // Expanded toggle submenus display both actions, not just the current state.
  const controlsFor = (group) => group.controls;

  const visibleGroups = OPERATION_GROUPS.filter((group) => {
    if (groups && !groups.includes(group.key)) {
      return false;
    }

    if (group.supportedDatabases) {
      return group.supportedDatabases.includes(selectedDB);
    }

    if (group.mysqlOnly) {
      return selectedDB === "MYSQL";
    }

    return true;
  });

  return (
    <>
    {/* runshore-accordion-group: "Choose database" is in the left column's group (one panel open at a time);
        a page's own panel (Workload, Failover / PITR ...) keeps its own state under its own id */}
    <CollapsibleSection id={showSelect ? "demo.database" : `demo.ops.${String(title).toLowerCase().replace(/[^a-z0-9]+/g, "-")}`}
      group={showSelect ? "demo.left" : undefined}
      style={{
        ...styles.panel,
        borderRadius: "5px",
        flex: "0 1 auto",
        minHeight: 0,
      }}
    >
      <header
        style={{
          ...styles.panelHeader,
        }}
      >
        <h2
          style={{
            ...styles.panelTitle,
            width: "100%",
            textAlign: "center",
          }}
        >
          {title}
        </h2>
      </header>

      <div
        style={{
          padding: "8px 8px 6px",
          display: "flex",
          flexDirection: "column",
          gap: "3px",
        }}
      >

        {showSelect && (
        <PanelSelect
          id="database-select"
          ariaLabel="Database Platform"
          style={{
            ...styles.formSelect,
            padding: "4px 8px",
            minWidth: 0,
            width: "100%",
          }}
          value={selectedDB}
          onChange={(event) =>
            dispatch({
              type: "SET_DATABASE",
              database: {
                selected: event.target.value,
                action: "VALIDATE",
              },
            })
          }
          options={[
            { value: "NONE", label: "Choose a database" },
            ...DATABASE_OPTIONS.map((database) => {
              const runsHere = databaseRunsOn(database, state.scope);
              return {
                value: database,
                label: runsHere ? displayName(database) : `${displayName(database)} (on request)`,
                disabled: !runsHere,
                title: runsHere ? undefined : LOCAL_ONLY_NOTE,
              };
            }),
          ]}
        />
        )}

        {/* dbplat-diagnostics-find: FIND RESULTS removed - search is built into the diagnostics output */}

        {showSelect && selectedLocalOnly && (
          <div style={{ color: "#A4AAB3", fontSize: PANEL_TEXT, lineHeight: 1.4, padding: "2px 2px 0" }}>
            {LOCAL_ONLY_NOTE}
          </div>
        )}

        <div
          style={{
            height: "1px",
            backgroundColor: "#313742",
            margin: "1px 0",
          }}
        />

        {visibleGroups.map((group) => {
          const expanded = groups ? true : openGroup === group.key;
          const groupState = group.toggle ? toggleOn[group.key] : null;
          const progress = inProgressLabel(group, activeOperation);
          // runshore-deploy-state-v1: Deploying… / Deployed (only when ready) / Failed / Not deployed
          const stateText = group.key === "operation"
            ? deployStateText({ deployed: groupState, podState: selectedDBDeployState, deployFailed })
            : (groupState ? "RUNNING" : "STOPPED");
          const stateColor = progress || stateText === "DEPLOYING…"
            ? "#E0B26A"
            : stateText === "FAILED"
              ? "#E07A7A"
              : (groupState ? "#82C9A8" : "#A4AAB3");

          return (
            <div
              key={group.key}
              style={{
                border: "1px solid #343C48",
                borderRadius: "5px",
                background: expanded ? "#202631" : "#1C222C",
                overflow: "hidden",
              }}
            >
              <button
                type="button"
                aria-expanded={expanded}
                aria-controls={`database-actions-${group.key}`}
                title={group.title || `${group.label} actions`}
                onClick={() => { if (!groups) setOpenGroup(expanded ? null : group.key); }}
                style={{
                  display: "flex",
                  alignItems: "center",
                  justifyContent: "space-between",
                  width: "100%",
                  minHeight: "31px",
                  padding: "6px 9px",
                  border: 0,
                  background: expanded ? "#293342" : "transparent",
                  color: "#E3E7EC",
                  fontFamily: "var(--font-sans)",
                  fontSize: PANEL_TEXT,
                  fontWeight: 600,
                  letterSpacing: "0.055em",
                  textAlign: "left",
                  cursor: groups ? "default" : "pointer",
                }}
              >
                <span>{group.label}</span>
                <span style={{ display: "flex", alignItems: "center", gap: "7px" }}>
                  {groupState !== null && (
                    <span style={{
                      color: stateColor,
                      fontSize: "11px",
                      fontWeight: 500,
                      letterSpacing: "0.02em",
                    }}>
                      {sentenceCase(progress || stateText)}
                    </span>
                  )}
                  {!groups && (
                    <span aria-hidden="true" style={{ color: "#9AA5B3", fontSize: "11px" }}>
                      {expanded ? "−" : "+"}
                    </span>
                  )}
                </span>
              </button>

              {expanded && (
                <div
                  id={`database-actions-${group.key}`}
                  style={{
                    display: "grid",
                    gridTemplateColumns: "repeat(2, minmax(0, 1fr))",
                    gap: "6px",
                    padding: "7px",
                    borderTop: "1px solid #343C48",
                  }}
                >
                  {controlsFor(group).map((control) => {
                    const controlAction = String(control.action || "").toUpperCase();
                    const isActiveOperation =
                      Boolean(control.action) && activeOperation === controlAction;
                    const disabled =
                      group.pending ||
                      !control.action ||
                      (control.supportedDatabases &&
                        !control.supportedDatabases.includes(selectedDB)) ||
                      isDatabaseActionBlocked(control.action);

                    return (
                      <button
                        key={control.action || control.label}
                        type="button"
                        aria-label={`${group.label} ${control.label}`}
                        title={control.planned
                          ? "Planned — not implemented in backend"
                          : (control.title || `${control.label} — ${group.label}`)}
                        disabled={disabled}
                        onClick={() => {
                          setClickedAction(control.action);
                          dispatch({
                            type: "SET_DATABASE",
                            database: { action: control.action },
                          });
                          handleDatabaseExecution(control.action);
                        }}
                        style={{
                          ...operationButtonStyle(
                            styles,
                            control.tone,
                            disabled,
                            isActiveOperation
                          ),
                          width: "100%",
                          minWidth: 0,
                          minHeight: "30px",
                          padding: "6px 5px",
                          whiteSpace: "nowrap",
                          overflow: "hidden",
                          textOverflow: "ellipsis",
                        }}
                      >
                        {group.pending
                          ? "SOON"
                          : isActiveOperation
                            ? "\u00A0"
                            : control.label}
                      </button>
                    );
                  })}
                </div>
              )}
            </div>
          );
        })}
      </div>
    </CollapsibleSection>

    {diagnosticsFindOpen && (
      <DiagnosticsFindModal
        output={diagnosticsOutput}
        database={selectedDB}
        scope={state.scope}
        onClose={() => setDiagnosticsFindOpen(false)}
      />
    )}
    </>
  );
}
