import React from "react";

export default function ClusterInfrastructureModal({
  open,
  styles,
  pipelineStatus,
  teardownCheckLoading,
  teardownCheckResult,
  onClose,
  onDeploy,
  onDestroyCluster,
  onDestroyInfrastructure,
  onVerify,
}) {
  if (!open) return null;

  return (
    <div
      style={styles.modalOverlay}
      onClick={onClose}
    >
      <div
        style={{
          ...styles.modalWindow,
          width: "460px",
        }}
        onClick={(e) => e.stopPropagation()}
      >
        <div
          style={{
            backgroundColor: "#2A2F3A",
            padding: "14px 16px",
            borderBottom: "1px solid #EF4444",
            fontFamily:
              '"SF Mono","JetBrains Mono","Fira Code","Cascadia Code",Consolas,Menlo,monospace',
            fontWeight: "bold",
            color: "#EF4444",
            fontSize: "13px",
          }}
        >
          ⚠ CLUSTER INFRASTRUCTURE
        </div>

        <div style={{ padding: "16px" }}>

          <div
            style={{
              color: "#A4AAB3",
              fontSize: "11px",
              marginBottom: "10px",
            }}
          >
            Provisions the Kubernetes cluster directly without deploying a
            database first. This invokes the same deployment pipeline used by
            the database platform, allowing infrastructure provisioning to be
            performed independently.
          </div>

          <button
            style={{
              ...styles.btnPrimary,
              backgroundColor: "#3B82F6",
              marginBottom: "16px",
            }}
            disabled={pipelineStatus === "RUNNING"}
            onClick={onDeploy}
          >
            Deploy Kubernetes
          </button>

          <div
            style={{
              borderTop: "1px dashed #313742",
              paddingTop: "14px",
              marginBottom: "14px",
            }}
          >
            <div
              style={{
                color: "#A4AAB3",
                fontSize: "11px",
                marginBottom: "10px",
              }}
            >
              Destroy the Kubernetes cluster only without removing the
              supporting cloud infrastructure.
            </div>
          </div>

          <button
            style={{
              ...styles.btnPrimary,
              backgroundColor: "#F59E0B",
              marginBottom: "10px",
            }}
            disabled={pipelineStatus === "RUNNING"}
            onClick={onDestroyCluster}
          >
            Destroy Kubernetes Cluster
          </button>

          <button
            style={{
              ...styles.btnPrimary,
              backgroundColor: "#F59E0B",
            }}
            disabled={pipelineStatus === "RUNNING"}
            onClick={onDestroyInfrastructure}
          >
            Destroy Infrastructure
          </button>

          <div
            style={{
              borderTop: "1px dashed #313742",
              marginTop: "14px",
              paddingTop: "14px",
            }}
          >
            <button
              style={{
                ...styles.btnRefresh,
                width: "100%",
                padding: "8px",
              }}
              onClick={onVerify}
              disabled={teardownCheckLoading}
            >
              {teardownCheckLoading
                ? "Checking..."
                : "✅ Verify Teardown"}
            </button>

            {teardownCheckResult && (
              <div style={{ marginTop: "10px" }}>
                {teardownCheckResult.checks.map((check, index) => (
                  <div
                    key={index}
                    style={{
                      fontSize: "11px",
                      padding: "4px 0",
                      display: "flex",
                      justifyContent: "space-between",
                      borderBottom: "1px dashed #313742",
                    }}
                  >
                    <span
                      style={{
                        color: check.clean
                          ? "#10B981"
                          : "#EF4444",
                      }}
                    >
                      {check.clean ? "✓" : "✗"} {check.name}
                    </span>

                    <span
                      style={{
                        color: "#A4AAB3",
                        textAlign: "right",
                        marginLeft: "10px",
                      }}
                    >
                      {check.detail}
                    </span>
                  </div>
                ))}
                <div
                  style={{
                    marginTop: "8px",
                    fontSize: "11px",
                    fontWeight: "bold",
                    color: teardownCheckResult.allClean
                      ? "#10B981"
                      : "#EF4444",
                  }}
                >
                  {teardownCheckResult.allClean
                    ? "✓ All clear — nothing found still running."
                    : "✗ Resources are still present — review the checks above."}
                </div>

                {teardownCheckResult.note && (
                  <div
                    style={{
                      marginTop: "6px",
                      fontSize: "10px",
                      color: "#A4AAB3",
                    }}
                  >
                    {teardownCheckResult.note}
                  </div>
                )}
              </div>
            )}

          </div>
        </div>

        <div
          style={{
            padding: "10px 16px",
            backgroundColor: "#2A2F3A",
            borderTop: "1px solid #313742",
            display: "flex",
            justifyContent: "flex-end",
          }}
        >
          <button
            style={styles.modalBtnAbort}
            onClick={onClose}
          >
            Close
          </button>
        </div>

      </div>
    </div>
  );
}
