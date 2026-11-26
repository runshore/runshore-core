// dbplat-observe-mode: RunShore has two modes.
//   build   -- RunShore's own databases (deploy, workload, assess, monitor, destroy).
//   observe -- customer-owned databases (connect, discover, activity, assess, monitor), read-only.
// The mode and the OBSERVE view live in the URL (?mode=observe&view=connect) so refresh,
// bookmarks and direct links keep them. No router library is needed.

export const APP_MODES = ["build", "observe"];
export const OBSERVE_VIEWS = ["connect", "discover", "activity", "assess", "monitor"];

function params() {
  try {
    return new URLSearchParams(window.location.search);
  } catch {
    return new URLSearchParams();
  }
}

export function readAppMode() {
  const mode = (params().get("mode") || "").toLowerCase();
  return APP_MODES.includes(mode) ? mode : "build";
}

export function readObserveView() {
  const view = (params().get("view") || "").toLowerCase();
  return OBSERVE_VIEWS.includes(view) ? view : "connect";
}

// writeUrl updates the address bar without a reload. BUILD keeps a clean URL.
export function writeUrl(mode, view) {
  try {
    const p = params();
    if (mode === "observe") {
      p.set("mode", "observe");
      p.set("view", OBSERVE_VIEWS.includes(view) ? view : "connect");
    } else {
      p.delete("mode");
      p.delete("view");
    }
    const query = p.toString();
    const url = `${window.location.pathname}${query ? `?${query}` : ""}${window.location.hash}`;
    window.history.pushState({ mode, view }, "", url);
  } catch {
    // The address bar is a convenience; the mode still switches in memory.
  }
}
