// dbplat-in-progress-label
//
// While a job that THIS panel started is running, the group whose button
// started it shows what the job is doing (DEPLOYING..., REGISTERING...)
// instead of the live status. The live status is polled from the cluster /
// observability tool and can already read DEPLOYED or REGISTERED a few
// seconds before the job has finished its own checks.
//
// Used by DatabaseOperationsPanel and ObservabilityOperationsPanel, so every
// database, tool and scope behaves the same way.

const PROGRESS_LABELS = {
  DEPLOY: "DEPLOYING…",
  DESTROY: "DESTROYING…",
  REGISTER: "REGISTERING…",
  UNREGISTER: "UNREGISTERING…",
  "START WORKLOAD": "STARTING…",
  "STOP WORKLOAD": "STOPPING…",
};

export function inProgressLabel(group, activeOperation) {
  const op = String(activeOperation || "").toUpperCase();
  if (!op || !group || !Array.isArray(group.controls)) return "";
  const startedHere = group.controls.some(
    (control) => String(control.action || "").toUpperCase() === op
  );
  return startedHere ? PROGRESS_LABELS[op] || "IN PROGRESS…" : "";
}
