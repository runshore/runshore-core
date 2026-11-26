import React from "react";
import "./PlatformStatus.css";

export default function PlatformStatus({
  environment,
  target,
  database,
  observability,
  workload,
  pipeline,
}) {
  const pipelineClass =
    pipeline === "FAILED"
      ? "badge-failed"
      : "badge-running";

  return (
    <section className="action-section platform-status">
      <h3>Platform Status</h3>

      <div className="platform-row">
        <span className="platform-label">Environment</span>
        <span className="platform-value">
          {(environment ?? "NONE").toUpperCase()}
        </span>
      </div>

      <div className="platform-row">
        <span className="platform-label">Target</span>
        <span className="platform-value">
          {(target ?? "NONE").toUpperCase()}
        </span>
      </div>

      <div className="platform-row">
        <span className="platform-label">Database</span>
        <span className="platform-value">
          {(database ?? "NONE").toUpperCase()}
        </span>
      </div>

      <div className="platform-row">
        <span className="platform-label">Observability</span>
        <span className="platform-value">
          {(observability ?? "NONE").toUpperCase()}
        </span>
      </div>

      <div className="platform-row">
        <span className="platform-label">Workload</span>
        <span className="platform-value">
          {workload ?? "NONE"}
        </span>
      </div>

      <div className="platform-row">
        <span className="platform-label">Pipeline</span>
        <span className={pipelineClass}>
          {pipeline ?? "UNKNOWN"}
        </span>
      </div>
    </section>
  );
}
