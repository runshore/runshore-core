import React from "react";

function ExecutionPlan({ steps }) {
  return (
    <div
      style={{
        marginBottom: "12px",
      }}
    >
      <div
        style={{
          color: "#A4AAB3",
          fontSize: "10px",
          marginBottom: "6px",
          letterSpacing: "0.05em",
        }}
      >
        EXECUTION PLAN
      </div>

      {steps.map((step, index) => (
        <div
          key={`${step.step}-${index}`}
          style={{
            fontSize: "11px",
            padding: "4px 0",
            borderBottom: "1px dashed #313742",
          }}
        >
          <span
            style={{
              color:
                step.status === "will_run"
                  ? "#F59E0B"
                  : "#A4AAB3",
            }}
          >
            {step.conditional
              ? step.status === "will_run"
                ? "⚠ "
                : "✓ "
              : "• "}
          </span>

          {step.step}

          {step.status === "will_run" &&
            step.ifNeeded && (
              <div
                style={{
                  color: "#F59E0B",
                  fontSize: "10px",
                  marginLeft: "16px",
                }}
              >
                → {step.ifNeeded}
              </div>
            )}

          {step.warning && (
            <div
              style={{
                color: "#EF4444",
                fontSize: "10px",
                marginLeft: "16px",
                fontWeight: "bold",
              }}
            >
              ⚠ {step.warning}
            </div>
          )}
        </div>
      ))}
    </div>
  );
}

// dbplat-local-capacity: on the local cluster, one database and one monitoring
// tool at a time is recommended; the operator can override ("Deploy anyway").
function LocalCapacityWarning({ load }) {
  const gb = (bytes) => (bytes / 1073741824).toFixed(1);
  const cpus = (milli) => (milli % 1000 ? (milli / 1000).toFixed(1) : String(milli / 1000));
  return (
    <div
      style={{
        color: "#FBBF24",
        border: "1px solid #F59E0B",
        borderRadius: "4px",
        padding: "10px",
        marginBottom: "12px",
        fontSize: "11px",
        lineHeight: "1.5",
      }}
    >
      <div style={{ fontWeight: "bold", marginBottom: "6px" }}>
        ⚠ Local cluster: one at a time recommended
      </div>
      {load.others.length > 0 && (
        <div>
          Already deployed: <strong>{load.others.map((item) => item.name).join(", ")}</strong>
        </div>
      )}
      <div>
        Cluster size: <strong>{cpus(load.cpu_allocatable_m)} CPUs, {gb(load.mem_allocatable_b)} GB</strong>
        {" · "}Reserved: <strong>{load.cpu_pct}% CPU, {load.mem_pct}% memory</strong>
      </div>
      <div style={{ marginTop: "6px", color: "#F9FAFB" }}>
        {load.high
          ? `The cluster is already more than ${load.warn_reserved_pct}% reserved, so this deployment will probably not fit: pods can stay Pending with "Insufficient cpu", and backups, failovers and tests can fail.`
          : 'Running several databases or monitoring tools on one local cluster can leave too little room for backups, failovers and tests (they then fail with "Insufficient cpu").'}
      </div>
      <div style={{ marginTop: "6px", color: "#A4AAB3" }}>
        Tested with {load.tested_baseline}. Recommended: destroy what you are not using first.
        If you have given the cluster more CPUs and memory, you can continue.
      </div>
    </div>
  );
}

export default function PipelineModal({
  styles,
  modalActive,
  pendingTask,
  domainScope,
  abortPipelineTask,
  executePipelineTask,
}) {
  if (!modalActive || !pendingTask) {
    return null;
  }

  const plan = pendingTask.plan;
  const isDestroy = pendingTask.action === "DESTROY";

  const borderColor = isDestroy
    ? "#EF4444"
    : "#3B82F6";

  const requiresTypedConfirm =
    isDestroy &&
    ["KUBERNETES", "INFRASTRUCTURE"].includes(
      pendingTask.name
    );

  // Real cluster identifier now comes from the backend's plan response
  // (plan.clusterIdentifier, set per-provider from cloud_provider.go's
  // cloudProviders map). Was hardcoded to "platform-eks-dev" -- AWS's
  // own old, stale identifier -- for every provider including Azure/GCP
  // destroys, confirmed live this session as a real safety-confirmation
  // bug, not cosmetic: an Azure destroy asked to type an AWS value that
  // had never even matched AWS's own current cluster name.
  const clusterIdentifier = plan?.clusterIdentifier || "";

  // Simple confirmation for cloud destroys (typed cluster name removed by
  // request). The warning below still names the exact cluster.

  return (
    <div style={styles.modalOverlay}>
      <div
        style={{
          ...styles.modalWindow,
          borderColor,
        }}
      >
        <div
          style={{
            backgroundColor: "#2A2F3A",
            padding: "14px 16px",
            borderBottom: "1px solid",
            borderColor,
            fontFamily:
              '"SF Mono","JetBrains Mono","Fira Code","Cascadia Code",Consolas,Menlo,monospace',
            fontWeight: "bold",
            color: borderColor,
            fontSize: "12px",
          }}
        >
          🔧 PIPELINE AUTHORIZATION PROTOCOL
        </div>

        <div
          style={{
            padding: "20px 16px",
            fontSize: "12px",
            lineHeight: "1.5",
            color: "#F9FAFB",
          }}
        >
          <p>
            Confirm deployment matrix request.
          </p>

          <p>
            <strong>Target:</strong>{" "}
            {pendingTask.name}
            <br />
            <strong>Action:</strong>{" "}
            {pendingTask.action}
            <br />
            <strong>Provider:</strong>{" "}
            {domainScope}
          </p>

          {pendingTask.localLoad?.warn && (
            <LocalCapacityWarning load={pendingTask.localLoad} />
          )}

          {plan?.blocked && (
            <div
              style={{
                color: "#EF4444",
                border: "1px solid #EF4444",
                borderRadius: "4px",
                padding: "10px",
                marginBottom: "12px",
              }}
            >
              [BLOCKED] {plan.blockedReason}
            </div>
          )}

          {plan &&
            !plan.blocked &&
            plan.steps?.length > 0 && (
              <ExecutionPlan
                steps={plan.steps}
              />
            )}

          {!plan && (
            <p>
              Accept parameters to dispatch
              command pipeline.
            </p>
          )}

          {!plan?.blocked &&
            requiresTypedConfirm && (
              <div
                style={{
                  marginTop: "12px",
                  border: "1px solid #EF4444",
                  borderRadius: "4px",
                  padding: "10px",
                }}
              >
                <div
                  style={{
                    color: "#EF4444",
                    fontSize: "10px",
                    marginBottom: "8px",
                  }}
                >
                  This destroys real {domainScope.toUpperCase()}{" "}
                  infrastructure.
                  <br />
                  <br />
                  Cluster{" "}
                  <strong>
                    {clusterIdentifier || "(loading...)"}
                  </strong>{" "}
                  and everything deployed on it will be permanently removed.
                </div>
              </div>
            )}
        </div>

        <div
          style={{
            padding: "12px 16px",
            backgroundColor: "#2A2F3A",
            borderTop: "1px solid #313742",
            display: "flex",
            justifyContent: "flex-end",
            gap: "12px",
          }}
        >
          <button
            type="button"
            style={styles.modalBtnAbort}
            onClick={abortPipelineTask}
          >
            {plan?.blocked
              ? "Close"
              : "Abort Task"}
          </button>

          {!plan?.blocked && (
            <button
              type="button"
              style={{
                ...styles.modalBtnConfirm,
                backgroundColor: borderColor,
              }}
              onClick={executePipelineTask}
            >
              {pendingTask.localLoad?.warn ? "Deploy anyway" : "Confirm Action"}
            </button>
          )}
        </div>
      </div>
    </div>
  );
}
