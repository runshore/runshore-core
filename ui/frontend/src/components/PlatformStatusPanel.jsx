import React from "react";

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
      { label: "Database", value: selectedDB ?? "NONE", color: databaseRunning ? "#3B82F6" : "#68707C" },
      { label: "DB status", value: databaseStatusLabel, color: databaseRunning ? "#10B981" : "#68707C" },
      { label: "Observability", value: selectedTool ?? "NONE", color: observabilityRunning ? "#3B82F6" : "#68707C" },
      { label: "OB status", value: observabilityStatusLabel, color: observabilityRunning ? "#10B981" : "#68707C" },
      { label: "Registration", value: registrationLabel, color: registrationColor },
      { label: "Workload", value: workloadStatus ?? "IDLE" },
      { label: "Pipeline", value: pipelineStatus ?? "READY" },
    ];
    return (
      <section
        aria-label="Platform status"
        style={{ ...styles.panel, height: "auto", flexDirection: "row", flexWrap: "wrap", alignItems: "center", gap: "6px 18px", padding: "8px 12px", fontSize: "12px" }}
      >
        <span style={{ color: "#A4AAB3", letterSpacing: "0.08em", textTransform: "uppercase" }}>Platform status</span>
        {items.map((item) => (
          <span key={item.label} style={{ whiteSpace: "nowrap" }}>
            <span style={{ color: "#A4AAB3" }}>{item.label} </span>
            <strong style={item.color ? { color: item.color } : undefined}>{item.value}</strong>
          </span>
        ))}
      </section>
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
              <span style={{ color: "#E2E8F0", fontSize: "12px", fontWeight: 600 }}>
                Environment
              </span>

              <strong>
                {(isCloudScope ? "cloud" : "local").toUpperCase()}
              </strong>
            </div>

            <div style={styles.listRow}>
              <span style={{ color: "#E2E8F0", fontSize: "12px", fontWeight: 600 }}>
                Target
              </span>

              <strong>
                {(domainScope ?? "LOCAL").toUpperCase()}
              </strong>
            </div>

            <div style={styles.listRow}>
              <span style={{ color: "#E2E8F0", fontSize: "12px", fontWeight: 600 }}>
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
              <span style={{ color: "#E2E8F0", fontSize: "12px", fontWeight: 600 }}>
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
              <span style={{ color: "#E2E8F0", fontSize: "12px", fontWeight: 600 }}>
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
              <span style={{ color: "#E2E8F0", fontSize: "12px", fontWeight: 600 }}>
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
              <span style={{ color: "#E2E8F0", fontSize: "12px", fontWeight: 600 }}>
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
              <span style={{ color: "#E2E8F0", fontSize: "12px", fontWeight: 600 }}>
                Workload
              </span>

              <strong>
                {workloadStatus ?? "IDLE"}
              </strong>
            </div>

            <div style={styles.listRow}>
              <span style={{ color: "#E2E8F0", fontSize: "12px", fontWeight: 600 }}>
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
