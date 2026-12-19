import React from "react";
import { BACKEND_ORIGIN } from "../services/hosts"; // dbplat-same-host-api

export default function ObservabilityPanel({
  observabilityPlatforms,
  observability,
  setObservability,
  obsAction,
  setObsAction,
  executePipeline,
}) {
  const handleExecute = () => {
    executePipeline(
      `${BACKEND_ORIGIN}/api/v1/observability/${obsAction}/${observability}`,
      observability,
      obsAction,
      false
    );
  };

  return (
    <section className="action-section">
      <h3>Observability Suite</h3>

      <div className="form-group">
        <label htmlFor="observability-select">
          Select Monitoring Tool
        </label>

        <select
          id="observability-select"
          value={observability}
          onChange={(event) => setObservability(event.target.value)}
        >
          <option value="">-- Choose Platform --</option>

          {observabilityPlatforms.map((platform) => (
            <option
              key={platform.id}
              value={platform.id}
            >
              {platform.name}
            </option>
          ))}
        </select>
      </div>

      <div className="form-group">
        <label htmlFor="observability-action">Action</label>

        <select
          id="observability-action"
          value={obsAction}
          onChange={(event) => setObsAction(event.target.value)}
        >
          <option value="deploy">Deploy Stack</option>
          <option value="validate">Validate Monitoring</option>
          <option value="destroy">Teardown Stack</option>
        </select>
      </div>

      <button
        type="button"
        className="action-btn"
        disabled={!observability}
        onClick={handleExecute}
      >
        Execute Observability Pipeline
      </button>
    </section>
  );
}
