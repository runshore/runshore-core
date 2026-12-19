import React from "react";
import { BACKEND_ORIGIN } from "../services/hosts"; // dbplat-same-host-api

export default function DatabasePanel({
  platforms,
  database,
  setDatabase,
  dbAction,
  setDbAction,
  workloadStatus,
  executePipeline,
  setWorkloadStatus,
}) {
  const handleDatabaseChange = (event) => {
    setDatabase(event.target.value);
    setWorkloadStatus("FETCHING...");
  };

  const handleExecute = () => {
    executePipeline(
      `${BACKEND_ORIGIN}/api/v1/platforms/${dbAction}/${database}`,
      database,
      dbAction,
      false
    );
  };

  return (
    <section className="action-section">
      <h3>Database Operations</h3>

      <div className="form-group">
        <label htmlFor="database-select">Select Target Database</label>

        <select
          id="database-select"
          value={database}
          onChange={handleDatabaseChange}
        >
          <option value="">-- Choose Database --</option>

          {platforms.map((platform) => (
            <option key={platform.id} value={platform.id}>
              {platform.name}
            </option>
          ))}
        </select>
      </div>

      <div className="form-group">
        <label htmlFor="database-action">Action</label>

        <select
          id="database-action"
          value={dbAction}
          onChange={(event) => setDbAction(event.target.value)}
        >
          <option value="deploy">Deploy Environment</option>
          <option value="assessment">Run Assessment</option>
          <option value="validate">Validate Setup</option>
          <option value="destroy">Destroy Environment</option>
        </select>
      </div>

      <button
        type="button"
        className="action-btn"
        disabled={!database}
        onClick={handleExecute}
      >
        Execute DB Pipeline
      </button>
    </section>
  );
}
