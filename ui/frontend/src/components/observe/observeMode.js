// dbplat-observe-mode: RunShore has two worlds, shown with one layout.
//   LIVE (internal id observe) -- the customer's own databases. Read only. Green.
//   DEMO (internal id build)   -- databases RunShore deployed itself. Amber.
// Both use the same views; Workload, Failover / PITR and Environment are DEMO only
// (shown locked in LIVE so the menu keeps its shape). Environment holds the
// Platform Operations screen until each of its functions has moved.
// The world and the view live in the URL so refresh, bookmarks and links keep them:
//   ?mode=observe&view=connect (LIVE), ?mode=demo&view=assess (DEMO), no mode = DEMO Environment.

export const APP_MODES = ["build", "observe"];
export const SHARED_VIEWS = ["connect", "discover", "activity", "assess", "monitor"];
export const DEMO_ONLY_VIEWS = ["workload", "failover", "environment"];
export const OBSERVE_VIEWS = [...SHARED_VIEWS, ...DEMO_ONLY_VIEWS];

export const isLive = (mode) => mode === "observe";
export const defaultView = (mode) => (isLive(mode) ? "connect" : "environment");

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
  const view = (params().get("view") || "").toLowerCase();
  return OBSERVE_VIEWS.includes(view) ? view : defaultView(mode);
}

// writeUrl updates the address bar without a reload. DEMO Environment keeps a clean URL.
export function writeUrl(mode, view) {
  try {
    const p = params();
    const v = OBSERVE_VIEWS.includes(view) ? view : defaultView(mode);
    if (isLive(mode)) {
      p.set("mode", "observe");
      p.set("view", v);
    } else if (v === "environment") {
      p.delete("mode");
      p.delete("view");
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
