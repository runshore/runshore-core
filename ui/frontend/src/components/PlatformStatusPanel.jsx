import CollapsibleSection from "./shared/CollapsibleSection"; // runshore-collapse-panels
import { displayName, sentenceCase } from "./shared/displayText"; // runshore-sentence-case
import React, { useRef } from "react";
import useFitToWindow from "./shared/useFitToWindow"; // runshore-fit-window

export default function PlatformStatusPanel({
  styles,
  domainScope,
  isCloudScope,
  selectedDB,
  selectedDBDeployed,
  selectedTool,
  workloadStatus,
  pipelineStatus,
  containerList,
  registrationStatus,
  // compact: one line of chips (DEMO Databases). Environment and Target are left out:
  // the top row already shows ENVIRONMENT and SCOPE.
  compact = false,
}) {
  // runshore-fit-window: the status list stops at the bottom of the window and scrolls inside.
  const listRef = useRef(null);
  const listMax = useFitToWindow(listRef);
  const dockerDatabaseRunning = containerList.some((container) => {
    const name = String(container.name || "").toLowerCase();
    const database = String(selectedDB || "").toLowerCase();

    if (!database || database === "none") {
      return false;
    }

    const normalizedDatabase =
      database === "postgresql" ? "postgres" : database;

    return name === `${normalizedDatabase}-assessment`;
  });

  // Docker: exact "<db>-assessment" container (immune to helper containers
  // like "mysql-splunk-otel"). Kubernetes/cloud: same detection the
  // DATABASE buttons use (pods are e.g. "pxc-db-pxc-0", never
  // "<db>-assessment"), so PLATFORM STATUS and the buttons always agree.
  const databaseRunning =
    domainScope === "docker"
      ? dockerDatabaseRunning
      : Boolean(selectedDBDeployed);

  const observabilityRunning = containerList.some((container) => {
    const name = String(container.name || "").toLowerCase();
    const observability = String(selectedTool || "").toLowerCase();

    if (!observability || observability === "none") {
      return false;
    }

    return name.includes(observability);
  });

  const registrationLabel =
    registrationStatus === true
      ? "TRUE"
      : registrationStatus === false
        ? "FALSE"
        : "UNKNOWN";

  const registrationColor =
    registrationStatus === true
      ? "#10B981"
      : registrationStatus === false
        ? "#68707C"
        : "#F59E0B";

  const databaseStatusLabel =
    selectedDB && selectedDB !== "NONE"
      ? databaseRunning
        ? "RUNNING"
        : "STOPPED"
      : "UNKNOWN";

  const observabilityStatusLabel =
    selectedTool && selectedTool !== "NONE"
      ? observabilityRunning
        ? "RUNNING"
        : "STOPPED"
      : "UNKNOWN";

  if (compact) {
    const items = [
      { label: "Database", value: selectedDB ?? "NONE", color: "#60A5FA" },
      { label: "DB status", value: databaseStatusLabel, color: databaseRunning ? "#10B981" : "#9CA3AF" },
      { label: "Observability", value: selectedTool ?? "NONE", color: "#60A5FA" },
      { label: "OB status", value: observabilityStatusLabel, color: observabilityRunning ? "#10B981" : "#9CA3AF" },
      { label: "Registration", value: registrationLabel, color: registrationColor },
      { label: "Workload", value: workloadStatus ?? "IDLE", color: "#E5E7EB" },
      { label: "Pipeline", value: pipelineStatus ?? "READY", color: pipelineStatus === "FAILED" ? "#F28B82" : "#E5E7EB" },
    ];
    return (
      <CollapsibleSection id="demo.platformStatus" group="demo.left"
        aria-label="Platform status"
        style={{ ...styles.panel, display: "flex", flexDirection: "column", width: "100%", height: "auto", minHeight: 0, padding: 0, gap: 0 }}
      >
        <header style={{ ...styles.panelHeader, display: "flex", justifyContent: "space-between", alignItems: "center", gap: "10px" }}>
          <h3 title="Live runtime and operation state" style={{ ...styles.panelTitle, margin: 0 }}>Platform status</h3>
        </header>
        {/* runshore-fit-screen: one line per item (label | value), like the Operation rows above */}
        <div ref={listRef} style={{ display: "flex", flexDirection: "column", gap: "4px", padding: "8px 10px 10px", maxHeight: listMax, overflowY: "auto" }}>
          {items.map((item) => (
            <div key={item.label} style={{ minWidth: 0, display: "flex", justifyContent: "space-between", alignItems: "center", gap: "8px", padding: "6px 10px", border: "1px solid #313742", borderRadius: "6px", background: "#202630" }}>
              <span style={{ color: "#A4AAB3", fontSize: "11px", whiteSpace: "nowrap" }}>{sentenceCase(item.label)}</span>
              <strong style={{ color: item.color, fontSize: "11px", textAlign: "right", overflowWrap: "anywhere" }}>{displayName(item.value)}</strong>
            </div>
          ))}
        </div>
      </CollapsibleSection>
    );
  }

  return (
    <aside style={styles.leftTrack}>
      <section style={{ ...styles.panel, flex: 1 }}>
        <header style={styles.panelHeader}>
          <h2
            style={{
              ...styles.panelTitle,
              width: "100%",
              textAlign: "center",
            }}
          >
            Platform Status
          </h2>
        </header>

        <div style={styles.panelBody}>
          <div style={styles.listStack}>
            <div style={styles.listRow}>
              <span style={{ color: "#E2E8F0", fontSize: "11px", fontWeight: 600 }}>
                Environment
              </span>

              <strong>
                {(isCloudScope ? "cloud" : "local").toUpperCase()}
              </strong>
            </div>

            <div style={styles.listRow}>
              <span style={{ color: "#E2E8F0", fontSize: "11px", fontWeight: 600 }}>
                Target
              </span>

              <strong>
                {(domainScope ?? "LOCAL").toUpperCase()}
              </strong>
            </div>

            <div style={styles.listRow}>
              <span style={{ color: "#E2E8F0", fontSize: "11px", fontWeight: 600 }}>
                Database
              </span>

              <strong
                style={{
                  color: databaseRunning
                    ? "#3B82F6"
                    : "#68707C",
                }}
              >
                {selectedDB ?? "NONE"}
              </strong>
            </div>

            <div style={styles.listRow}>
              <span style={{ color: "#E2E8F0", fontSize: "11px", fontWeight: 600 }}>
                DB Status
              </span>

              <strong
                style={{
                  color: databaseRunning
                    ? "#10B981"
                    : "#68707C",
                }}
              >
                {databaseStatusLabel}
              </strong>
            </div>

            <div style={styles.listRow}>
              <span style={{ color: "#E2E8F0", fontSize: "11px", fontWeight: 600 }}>
                Observability
              </span>

              <strong
                style={{
                  color: observabilityRunning
                    ? "#3B82F6"
                    : "#68707C",
                }}
              >
                {selectedTool ?? "NONE"}
              </strong>
            </div>

            <div style={styles.listRow}>
              <span style={{ color: "#E2E8F0", fontSize: "11px", fontWeight: 600 }}>
                OB Status
              </span>

              <strong
                style={{
                  color: observabilityRunning
                    ? "#10B981"
                    : "#68707C",
                }}
              >
                {observabilityStatusLabel}
              </strong>
            </div>

            <div style={styles.listRow}>
              <span style={{ color: "#E2E8F0", fontSize: "11px", fontWeight: 600 }}>
                Registration
              </span>

              <strong
                style={{
                  color: registrationColor,
                }}
              >
                {registrationLabel}
              </strong>
            </div>

            <div style={styles.listRow}>
              <span style={{ color: "#E2E8F0", fontSize: "11px", fontWeight: 600 }}>
                Workload
              </span>

              <strong>
                {workloadStatus ?? "IDLE"}
              </strong>
            </div>

            <div style={styles.listRow}>
              <span style={{ color: "#E2E8F0", fontSize: "11px", fontWeight: 600 }}>
                Pipeline
              </span>

              <strong>
                {pipelineStatus ?? "READY"}
              </strong>
            </div>
          </div>
        </div>
      </section>
    </aside>
  );
}
