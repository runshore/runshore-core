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
