import PanelSelect from "./shared/PanelSelect"; // runshore-panel-select
import { displayName, sentenceCase } from "./shared/displayText"; // runshore-sentence-case
import CollapsibleSection from "./shared/CollapsibleSection"; // runshore-collapse-panels
import React, { useState } from "react";
import usePlatform from "../hooks/usePlatform";
import { inProgressLabel } from "./operationProgress"; // dbplat-in-progress-label

// Same shared text size as the Database panel and Platform Status
// (styles/tokens.css --text-sm = 11px).
const PANEL_TEXT = "var(--text-sm, 11px)";

// runshore-cloudwatch-off-v1: CloudWatch is not offered until MariaDB on Amazon RDS; its code stays in observability/cloudwatch.
const OBSERVABILITY_OPTIONS = ["PMM", "NEWRELIC", "SPLUNK"];

const OPERATION_GROUPS = [
  {
    // One toggle button: green Deploy while the tool is not deployed,
    // red Destroy while it is (see controlsFor in the component).
    key: "operation",
    label: "Operation",
    title: "Deploy or destroy the observability platform",
    toggle: true,
    controls: [
      { label: "Deploy", action: "DEPLOY", tone: "start", title: "Deploy the observability platform" },
      { label: "Destroy", action: "DESTROY", tone: "stop", title: "Destroy the deployed observability platform" },
    ],
  },
  {
    // One toggle button: green Register while the database is not registered
    // with the tool (or the status is unknown), red Unregister while it is.
    key: "registration",
    label: "Registration",
    title: "Register or unregister the selected database with this observability platform",
    toggle: true,
    controls: [
      { label: "Register", action: "REGISTER", tone: "start", title: "Register the database with this observability platform" },
      { label: "Unregister", action: "UNREGISTER", tone: "stop", title: "Unregister the database from this observability platform" },
    ],
  },
];

const operationButtonStyle = (styles, tone, disabled) => ({
  ...styles.btnPrimary,
  flex: 1,
  minWidth: 0,
  minHeight: "26px",
  padding: "5px 7px",
  margin: 0,
  fontFamily: 'var(--font-sans)',
  fontSize: PANEL_TEXT,
  fontWeight: 400,
  lineHeight: "1.25",
  letterSpacing: ".005em",
  textTransform: "none",
  whiteSpace: "nowrap",
  textAlign: "center",
  borderRadius: "4px",
  color: tone === "stop" ? "#F0B1B1" : "#FFFFFF",
  backgroundColor: tone === "stop" ? "#383C40" : "#246B52",
  border: tone === "stop" ? "1px solid #C66A6A" : "1px solid #347D63",
  ...(disabled ? styles.btnDisabled : {}),
});

const activeButtonStyle = (tone) => ({
  backgroundColor: tone === "stop" ? "#493237" : "#2B8061",
  color: "#FFFFFF",
  boxShadow:
    tone === "stop"
      ? "0 0 0 1px rgba(198,106,106,.28)"
      : "0 0 0 1px rgba(50,168,121,.28)",
  animation: "database-operation-pulse 1.2s ease-in-out infinite",
  cursor: "wait",
  opacity: 1,
});

export default function ObservabilityOperationsPanel({
  styles,
  selectedTool,
  isObservabilityActionBlocked,
  sybaseSplunkKubernetesUnsupported,
  handleObservabilityExecution,
  pipelineStatus,
  selectedToolDeployed = false,
  registrationStatus = null,
}) {
  const { dispatch } = usePlatform();
  const pipelineRunning = String(pipelineStatus || "").toUpperCase() === "RUNNING";
  const [clickedAction, setClickedAction] = useState(null);
  // Only one observability action group is expanded at a time.
  const [openGroup, setOpenGroup] = useState(null);
  const [wasRunning, setWasRunning] = useState(pipelineRunning);

  if (wasRunning !== pipelineRunning) {
    setWasRunning(pipelineRunning);
    if (!pipelineRunning) setClickedAction(null);
  }

  const activeOperation =
    pipelineRunning && clickedAction ? String(clickedAction).toUpperCase() : "";

  const toggleOn = {
    operation: Boolean(selectedToolDeployed),
    registration: registrationStatus === true,
  };

  // Expanded submenus show both actions; the existing guards remain in force.
  const controlsFor = (group) => group.controls;

  const handleToolChange = (event) =>
    dispatch({
      type: "SET_OBSERVABILITY",
      observability: { selected: event.target.value },
    });

  return (
    <CollapsibleSection id="demo.observability" group="demo.left" style={{ ...styles.panel, borderRadius: "5px", flex: "1 1 auto", minHeight: 0, minWidth: 0 }}>
      <header style={{ ...styles.panelHeader }}>
        <h2 style={{ ...styles.panelTitle, width: "100%", textAlign: "center" }}>
          Choose observability
        </h2>
      </header>

      <div
        style={{
          padding: "8px",
          display: "flex",
          flexDirection: "column",
          gap: "6px",
          minHeight: 0,
        }}
      >
        <PanelSelect
          id="observability-tool"
          ariaLabel="Observability Platform"
          style={{ ...styles.formSelect, minWidth: 0, width: "100%", padding: "5px 8px" }}
          value={selectedTool}
          onChange={handleToolChange}
          options={[
            { value: "NONE", label: "Choose a platform" },
            ...OBSERVABILITY_OPTIONS.map((tool) => ({ value: tool, label: displayName(tool) })),
          ]}
        />

        <div style={{ height: "1px", backgroundColor: "#39404B", margin: "2px 0" }} />

        {OPERATION_GROUPS.map((group) => {
          const expanded = openGroup === group.key;
          const groupState = toggleOn[group.key];
          const progress = inProgressLabel(group, activeOperation);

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
                aria-controls={`observability-actions-${group.key}`}
                title={group.title}
                onClick={() => setOpenGroup(expanded ? null : group.key)}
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
                  fontWeight: 500,
                  letterSpacing: "0.055em",
                  textAlign: "left",
                  cursor: "pointer",
                }}
              >
                <span>{group.label}</span>
                <span style={{ display: "flex", alignItems: "center", gap: "7px" }}>
                  <span style={{
                    color: progress ? "#E0B26A" : (groupState ? "#82C9A8" : "#A4AAB3"),
                    fontSize: "11px",
                    fontWeight: 500,
                    letterSpacing: "0.02em",
                    whiteSpace: "nowrap", // runshore-narrow: "NOT REGISTERED" stays on one line
                  }}>
                    {sentenceCase(progress || (group.key === "operation"
                      ? (groupState ? "DEPLOYED" : "NOT DEPLOYED")
                      : (groupState ? "REGISTERED" : "NOT REGISTERED")))}
                  </span>
                  <span aria-hidden="true" style={{ color: "#9AA5B3", fontSize: "11px" }}>
                    {expanded ? "−" : "+"}
                  </span>
                </span>
              </button>

              {expanded && (
                <div
                  id={`observability-actions-${group.key}`}
                  style={{
                    display: "grid",
                    gridTemplateColumns: "repeat(2, minmax(0, 1fr))",
                    gap: "6px",
                    padding: "7px",
                    borderTop: "1px solid #343C48",
                  }}
                >
                  {controlsFor(group).map((control) => {
                    const unsupportedRegistration =
                      sybaseSplunkKubernetesUnsupported &&
                      (control.action === "REGISTER" || control.action === "UNREGISTER");
                    const disabled =
                      !control.action ||
                      isObservabilityActionBlocked(control.action) ||
                      unsupportedRegistration;
                    const active =
                      Boolean(control.action) &&
                      activeOperation === String(control.action).toUpperCase();

                    return (
                      <button
                        key={control.action || control.label}
                        type="button"
                        aria-label={`${group.label} ${control.label}`}
                        title={control.title}
                        disabled={disabled}
                        onClick={() => {
                          setClickedAction(control.action);
                          handleObservabilityExecution(control.action);
                        }}
                        style={{
                          ...operationButtonStyle(styles, control.tone, disabled),
                          width: "100%",
                          minWidth: 0,
                          minHeight: "30px",
                          padding: "6px 5px",
                          ...(active ? activeButtonStyle(control.tone) : {}),
                        }}
                      >
                        {active ? "\u00A0" : control.label}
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
  );
}
