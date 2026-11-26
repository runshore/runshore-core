/*
 * AI-generated refactor.
 * Extracted from App.jsx.
 * Owns rendering of the Containers discovery tab.
 */

import React from "react";

export default function useContainersTab({
  styles,
  domainScope,
  containerList,
}) {
  const renderDockerContainerRow = (container) => (
    <div
      key={container.id + container.name}
      style={{
        ...styles.containerLogBlock,
        display: "flex",
        justifyContent: "space-between",
      }}
    >
      <span>{container.status}</span>
      <span
        style={{
          color: container.name.includes("pmm") ? "#3B82F6" : "#10B981",
        }}
      >
        {container.name}
      </span>
    </div>
  );

  const renderKubernetesPodRow = (container) => (
    <div
      key={container.id + container.name}
      style={{
        ...styles.containerLogBlock,
        display: "flex",
        justifyContent: "space-between",
      }}
    >
      <span>{container.status}</span>
      <span style={{ color: "#A4AAB3" }}>{container.id}</span>
      <span
        style={{
          color: container.name.includes("pmm") ? "#3B82F6" : "#10B981",
        }}
      >
        {container.name}
      </span>
    </div>
  );

  const CONTAINERS_TAB_CONFIG = {
    docker: {
      columnLabel: "RUNTIME CONTAINER",
      emptyLabel: "environment containers",
      showNamespace: false,
      renderRow: renderDockerContainerRow,
    },
    kubernetes: {
      columnLabel: "POD",
      emptyLabel: "pods",
      showNamespace: true,
      renderRow: renderKubernetesPodRow,
    },
  };

  const renderContainersTab = () => {
    // docker is the only scope with a genuinely different container
    // shape. Every other provider (kubernetes, aws/EKS,
    // azure/AKS, gcp/GKE) is Kubernetes-backed and shares the
    // pod/namespace shape. Was a per-scope lookup with "multicloud" as
    // its own entry, identical to "kubernetes"; generalizes correctly
    // to the 4 new providers instead of needing more duplicate entries.
    const config =
      domainScope === "docker"
        ? CONTAINERS_TAB_CONFIG.docker
        : CONTAINERS_TAB_CONFIG.kubernetes;

    return (
      <>
        <div
          style={{
            color: "#A4AAB3",
            borderBottom: "1px solid #313742",
            paddingBottom: "4px",
            marginBottom: "8px",
            fontSize: "11px",
            display: "flex",
            justifyContent: "space-between",
          }}
        >
          <span>STATUS</span>
          {config.showNamespace && <span>NAMESPACE</span>}
          <span>{config.columnLabel}</span>
        </div>

        {containerList.length === 0 ? (
          <div
            style={{
              color: "#EF4444",
              textAlign: "center",
              paddingTop: "20px",
              fontFamily:
                '"SF Mono", "JetBrains Mono", "Fira Code", "Cascadia Code", Consolas, Menlo, monospace',
            }}
          >
            [WARN] No active {config.emptyLabel} discovered.
          </div>
        ) : (
          containerList.map(config.renderRow)
        )}
      </>
    );
  };

  return {
    renderContainersTab,
  };
}
