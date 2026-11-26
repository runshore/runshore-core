import React from "react";
export default function WorkloadPanel({ database, workloadStatus, executePipeline }) {
  if (!database) return null;
  const workloadRunning = workloadStatus.includes("RUNNING");
  const workloadUnavailable = workloadStatus === "IDLE" || workloadStatus === "FETCHING...";
  return <section className="action-section"><h3>Workload Controls</h3>
    <div className="workload-action-row">
      <button type="button" className="action-btn action-btn--start" disabled={workloadRunning} onClick={() => executePipeline("", database, "start", true)}>Start Workload</button>
      <button type="button" className="action-btn action-btn--stop" disabled={workloadUnavailable} onClick={() => executePipeline("", database, "stop", true)}>Stop Workload</button>
    </div></section>;
}
