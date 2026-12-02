// dbplat-observe-mode: RunShore has three workspaces, shown with one layout where they share views.
// runshore-workspace-remap-v1:
//   CUSTOMER (internal id observe) -- the customer's own databases. Connection details only. Read only. Green.
//   INHOUSE  (internal id inhouse) -- customer-supplied dumps restored into RunShore databases. Blue.
//   DEMO     (internal id build)   -- every RunShore action (as in V1) on RunShore-deployed databases. Amber.
//   learn                          -- the guided tour (sample data), reached with ?mode=learn.
// CUSTOMER and DEMO use the same views; Workload and Failover / PITR are DEMO only (shown locked in
// CUSTOMER so the menu keeps its shape).
// The workspace and the view live in the URL so refresh, bookmarks and links keep them:
//   ?mode=customer&view=connect, ?mode=inhouse, ?mode=demo&view=assess, no mode = DEMO Databases.
// An old link with view=environment opens DEMO Databases.

export const APP_MODES = ["build", "observe", "inhouse", "learn"];
export const SHARED_VIEWS = ["connect", "discover", "activity", "assess", "monitor"];
export const DEMO_ONLY_VIEWS = ["workload", "failover"];
export const OBSERVE_VIEWS = [...SHARED_VIEWS, ...DEMO_ONLY_VIEWS];
export const INHOUSE_ONLY_VIEWS = ["import"]; // runshore-inhouse-ui: Import is INHOUSE only

export const isLive = (mode) => mode === "observe";
export const defaultView = () => "connect";

function params() {
  try {
    return new URLSearchParams(window.location.search);
  } catch {
    return new URLSearchParams();
  }
}

export function readAppMode() {
  const mode = (params().get("mode") || "").toLowerCase();
  if (mode === "observe" || mode === "live" || mode === "customer") return "observe";
  if (mode === "inhouse") return "inhouse";
  if (mode === "learn") return "learn";
  return "build"; // ?mode=demo, legacy links and no mode open DEMO (all V1 actions).
}

export function readObserveView(mode = readAppMode()) {
  let view = (params().get("view") || "").toLowerCase();
  if (view === "collector") view = "monitor"; // Collector is part of Monitor now (old links)
  return [...OBSERVE_VIEWS, ...INHOUSE_ONLY_VIEWS].includes(view) ? view : defaultView(mode);
}

// writeUrl updates the address bar without a reload.
export function writeUrl(mode, view) {
  try {
    const p = params();
    const v = OBSERVE_VIEWS.includes(view) ? view : defaultView(mode);
    if (isLive(mode)) {
      p.set("mode", "customer");
      p.set("view", v);
    } else if (mode === "learn") {
      p.set("mode", "learn");
      p.set("view", v);
    } else if (mode === "inhouse") {
      p.set("mode", "inhouse");
      p.delete("view");
    } else {
      p.set("mode", "demo");
      p.set("view", v);
    }
    const query = p.toString();
    const url = `${window.location.pathname}${query ? `?${query}` : ""}${window.location.hash}`;
    window.history.pushState({ mode, view: v }, "", url);
  } catch {
    // The address bar is a convenience; the workspace still switches in memory.
  }
}
