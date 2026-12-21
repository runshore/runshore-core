// Ask AI search (TEI) on/off (RunShore 2, r5 phase 10).
// The buttons send one of two fixed actions to POST /api/v1/ai/tei and then follow the
// run at GET /api/v1/environment/status/:execution_id, showing the script's own output.
// There is no free text: anything but "on" or "off" is refused before a request is made.

const ACTIONS = {
  on: { label: "AI Search On", start: "Turning Ask AI meaning search on -- the model can take a few minutes to load..." },
  off: { label: "AI Search Off", start: "Turning Ask AI meaning search off..." },
};

export function teiActionLabel(action) {
  return Object.hasOwn(ACTIONS, action) ? ACTIONS[action].label : "";
}

// Runs one action. onUpdate(text, state) is called with state "running" or "done".
// Returns { ok, text }. fetchFn and sleep can be replaced in tests.
export async function runTeiAction(action, { origin, onUpdate, fetchFn = fetch, sleep = (ms) => new Promise((r) => setTimeout(r, ms)), intervalMs = 2000, maxMs = 10 * 60 * 1000 } = {}) {
  if (!Object.hasOwn(ACTIONS, action)) throw new Error(`Unknown action: ${String(action)}`);
  const say = (text, state) => { try { onUpdate?.(text, state); } catch { /* the screen must never break the run */ } };
  say(ACTIONS[action].start, "running");

  let started;
  try {
    const resp = await fetchFn(`${origin}/api/v1/ai/tei`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ action }),
    });
    started = { ok: resp.ok, data: await resp.json().catch(() => null) };
  } catch (error) {
    const text = `[ERROR] Could not reach the backend: ${error instanceof Error ? error.message : String(error)}`;
    say(text, "done");
    return { ok: false, text };
  }
  if (!started.ok || !started.data?.execution_id) {
    const text = `[ERROR] ${started.data?.error || "The request was not accepted."}`;
    say(text, "done");
    return { ok: false, text };
  }

  const id = encodeURIComponent(started.data.execution_id);
  const t0 = Date.now();
  while (Date.now() - t0 < maxMs) {
    await sleep(intervalMs);
    let data;
    try {
      const resp = await fetchFn(`${origin}/api/v1/environment/status/${id}`);
      data = resp.ok ? await resp.json() : null;
    } catch { data = null; }
    if (!data) continue; // a missed poll is not a failed run
    if (data.status === "running") { say(data.output || ACTIONS[action].start, "running"); continue; }
    const ok = data.status === "success";
    const text = data.output || (ok ? "Done." : `[ERROR] ${data.error || "The action failed."}`);
    say(text, "done");
    return { ok, text };
  }
  const text = "[ERROR] Still running after 10 minutes. Check it with: bash scripts/maintenance/tei_control.sh status";
  say(text, "done");
  return { ok: false, text };
}

// r5 phase 13: ONE button that shows the state and does the opposite when pressed.
// service is "on", "off" or anything else (unknown: the backend did not answer).
export function teiToggleView(service, busyAction) {
  if (busyAction === "on") return { label: "AI Search: starting...", action: null, dot: "#F59E0B", disabled: true };
  if (busyAction === "off") return { label: "AI Search: stopping...", action: null, dot: "#F59E0B", disabled: true };
  if (service === "on") return { label: "AI Search: On", action: "off", dot: "#10B981", disabled: false };
  if (service === "off") return { label: "AI Search: Off", action: "on", dot: "#6B7280", disabled: false };
  return { label: "AI Search: ?", action: null, dot: "#6B7280", disabled: true };
}

// Reads the read-only status the Ask AI tab already uses. Returns "on", "off" or "unknown".
export async function fetchTeiService(origin, fetchFn = fetch) {
  try {
    const resp = await fetchFn(`${origin}/api/v1/ai/search-status`);
    if (!resp.ok) return "unknown";
    const data = await resp.json();
    return data?.service === "on" || data?.service === "off" ? data.service : "unknown";
  } catch {
    return "unknown";
  }
}
