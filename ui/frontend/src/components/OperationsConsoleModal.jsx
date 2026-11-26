import React, { useEffect, useState } from "react";
import { PROXY_ORIGIN } from "../services/hosts"; // dbplat-same-host-api

const ALLOWED_SCOPES = new Set(["kubernetes", "aws", "azure", "gcp"]);

export default function OperationsConsoleModal({ scope, onClose }) {
  const normalizedScope = String(scope || "kubernetes").toLowerCase();
  const supported = ALLOWED_SCOPES.has(normalizedScope);
  const [frameRevision, setFrameRevision] = useState(0);
  const source = supported
    ? `${PROXY_ORIGIN}/kubernetes-monitor?scope=${encodeURIComponent(normalizedScope)}`
    : "about:blank";

  useEffect(() => {
    const onKeyDown = (event) => {
      if (event.key === "Escape") onClose?.();
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [onClose]);

  return (
    <div
      role="presentation"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) onClose?.();
      }}
      style={{
        position: "fixed",
        inset: 0,
        zIndex: 12000,
        display: "flex",
        alignItems: "center",
        justifyContent: "center",
        padding: "14px",
        background: "rgba(17, 21, 33, 0.86)",
        backdropFilter: "blur(5px)",
      }}
    >
      <section
        role="dialog"
        aria-modal="true"
        aria-labelledby="runshore-operations-console-title"
        style={{
          display: "flex",
          flexDirection: "column",
          width: "min(1600px, 98vw)",
          height: "min(1000px, 96vh)",
          minHeight: 0,
          overflow: "hidden",
          background: "#1C212B",
          border: "1px solid #464E58",
          borderRadius: "7px",
          boxShadow: "0 24px 80px rgba(0,0,0,.58)",
        }}
      >
        <header
          style={{
            display: "flex",
            alignItems: "center",
            justifyContent: "space-between",
            gap: "14px",
            padding: "10px 15px",
            background: "#232B35",
            borderBottom: "1px solid #3B4350",
            color: "#E3E7EC",
            fontFamily: 'system-ui, -apple-system, "Segoe UI", sans-serif',
          }}
        >
          <div style={{ minWidth: 0 }}>
            <h2
              id="runshore-operations-console-title"
              style={{
                margin: 0,
                fontSize: "12px",
                fontWeight: 600,
                letterSpacing: "0.055em",
              }}
            >
              RUNSHORE OPERATIONS CONSOLE
            </h2>
            <div style={{ marginTop: "3px", color: "#A2A9B2", fontSize: "10px" }}>
              Live workload health · events · resource usage · pod logs · {normalizedScope.toUpperCase()}
            </div>
          </div>
          <div style={{ display: "flex", alignItems: "center", gap: "7px", flexShrink: 0 }}>
            <button
              type="button"
              onClick={() => setFrameRevision((value) => value + 1)}
              disabled={!supported}
              style={{
                padding: "7px 11px",
                borderRadius: "4px",
                border: "1px solid #4A5460",
                background: "#2B3440",
                color: "#E3E7EC",
                fontSize: "10px",
                fontWeight: 600,
                cursor: supported ? "pointer" : "not-allowed",
              }}
            >
              Reload View
            </button>
            <button
              type="button"
              onClick={onClose}
              style={{
                padding: "7px 11px",
                borderRadius: "4px",
                border: "1px solid #59616B",
                background: "#323942",
                color: "#E7EAED",
                fontSize: "10px",
                fontWeight: 600,
                cursor: "pointer",
              }}
            >
              Close
            </button>
          </div>
        </header>

        <div style={{ flex: 1, minHeight: 0, background: "#1C212B" }}>
          {supported ? (
            <iframe
              key={`${normalizedScope}-${frameRevision}`}
              title="RunShore live Kubernetes operations monitor"
              src={source}
              style={{
                display: "block",
                width: "100%",
                height: "100%",
                border: 0,
                background: "#1C212B",
              }}
            />
          ) : (
            <div style={{ padding: "24px", color: "#F0CA7D", fontSize: "13px" }}>
              The Operations Console is available for Kubernetes, AWS, Azure and GCP scopes.
            </div>
          )}
        </div>
      </section>
    </div>
  );
}
