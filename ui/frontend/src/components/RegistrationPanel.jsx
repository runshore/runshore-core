import React from "react";
import { executeAction } from "../services/platformApi";

export default function RegistrationPanel({
  database,
  observability,
  domainScope,
  executePipeline,
}) {
  const disabled = !database || !observability;

  const runRegistration = async (action) => {
    try {
      const response = await executeAction({
        type: "REGISTRATION",
        target: observability,
        database,
        action: action.toUpperCase(),
        scope: domainScope || "kubernetes",
      });

      /*
       * Preserve the existing pipeline/output handling used by the UI.
       *
       * executePipeline historically received the resolved backend URL.
       * The scope-aware gateway now owns that routing decision, so the
       * response itself is passed through instead.
       */
      if (typeof executePipeline === "function") {
        executePipeline(response);
      }
    } catch (error) {
      console.error("[registration] execution failed:", error);

      if (typeof executePipeline === "function") {
        executePipeline({
          success: false,
          error: error.message || "Registration execution failed.",
        });
      }
    }
  };

  return (
    <section className="action-section">
      <h3>Platform Registration Pipeline</h3>

      <p style={{ color: "#A4AAB3" }}>
        Register or unregister the selected database with the selected
        observability platform.
      </p>

      <div
        style={{
          display: "flex",
          gap: "10px",
          marginTop: "20px",
          flexWrap: "wrap",
        }}
      >
        <button
          type="button"
          className="action-btn"
          disabled={disabled}
          onClick={() => runRegistration("REGISTER")}
        >
          Register
        </button>

        <button
          type="button"
          className="action-btn"
          disabled={disabled}
          onClick={() => runRegistration("VALIDATE")}
        >
          Validate
        </button>

        <button
          type="button"
          className="action-btn"
          disabled={disabled}
          onClick={() => runRegistration("UNREGISTER")}
        >
          Unregister
        </button>
      </div>
    </section>
  );
}
