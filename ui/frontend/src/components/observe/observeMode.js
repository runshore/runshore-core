// dbplat-observe-mode: RunShore has two worlds, shown with one layout.
//   LIVE (internal id observe) -- the customer's own databases. Read only. Green.
//   DEMO (internal id build)   -- databases RunShore deployed itself. Amber.
// Both use the same views; Workload and Failover / PITR are DEMO only (shown locked in
// LIVE so the menu keeps its shape). DEMO has no separate Environment screen: the platform
// actions are a bar above the DEMO menu, and each database action sits in its menu item.
// The world and the view live in the URL so refresh, bookmarks and links keep them:
//   ?mode=observe&view=connect (LIVE), ?mode=demo&view=assess (DEMO), no mode = DEMO Databases.
// An old link with view=environment opens DEMO Databases.

export const APP_MODES = ["build", "observe"];
export const SHARED_VIEWS = ["connect", "discover", "activity", "assess", "monitor"];
export const DEMO_ONLY_VIEWS = ["workload", "failover"];
export const OBSERVE_VIEWS = [...SHARED_VIEWS, ...DEMO_ONLY_VIEWS];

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
  if (mode === "observe" || mode === "live") return "observe";
  return "build";
}

export function readObserveView(mode = readAppMode()) {
  let view = (params().get("view") || "").toLowerCase();
  if (view === "collector") view = "monitor"; // Collector is part of Monitor now (old links)
  return OBSERVE_VIEWS.includes(view) ? view : defaultView(mode);
}

// writeUrl updates the address bar without a reload.
export function writeUrl(mode, view) {
  try {
    const p = params();
    const v = OBSERVE_VIEWS.includes(view) ? view : defaultView(mode);
    if (isLive(mode)) {
      p.set("mode", "observe");
      p.set("view", v);
    } else {
      p.set("mode", "demo");
      p.set("view", v);
    }
    const query = p.toString();
    const url = `${window.location.pathname}${query ? `?${query}` : ""}${window.location.hash}`;
    window.history.pushState({ mode, view: v }, "", url);
  } catch {
    // The address bar is a convenience; the world still switches in memory.
  }
}
