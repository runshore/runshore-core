/*
 * ACTIVITY history (dbplat-activity-history).
 *
 * ACTIVITY used to hold one log per scope in page memory: the next action on
 * the same scope replaced it, and a reload or Reset stack emptied it (seen
 * 13 Nov 2026: a New Relic DEPLOY log disappeared). Now every timed run is
 * kept, newest first, up to HISTORY_LIMIT per scope, and saved in this
 * browser so a reload brings it back. One rule for every scope, database and
 * tool. The full log of every run is also on disk in runtime/executions/.
 *
 * Only timed entries (real runs) are kept; one-off messages are shown but
 * not stored.
 */

export const HISTORY_LIMIT = 20;
export const STORAGE_KEY = "runshore.activityHistory.v1";
const MAX_SAVED_CHARS = 150000; // per entry, newest output kept
const RELOAD_NOTE =
  "\n\n[INFO] The page was reloaded while this was running, so it stopped " +
  "updating here. The full log is in runtime/executions/.";

// A run is identified by what ran and when it started (see runTimer.js).
export const runId = (entry) =>
  entry && entry.timed && entry.startedAt != null
    ? `${entry.timerKey || `${entry.type}|${entry.name}|${entry.action}`}@${entry.startedAt}`
    : null;

// Put entry first, or update it in place when it is the run already first.
export function recordEntry(list, entry) {
  const items = Array.isArray(list) ? list : [];
  const id = runId(entry);
  if (!id) return items;
  const rest = items.filter((item) => runId(item) !== id);
  return [entry, ...rest].slice(0, HISTORY_LIMIT);
}

// Replace the stored copy of one run (used when its clock is stopped).
export function updateEntry(list, entry) {
  const id = runId(entry);
  if (!id || !Array.isArray(list)) return list || [];
  return list.map((item) => (runId(item) === id ? entry : item));
}

const trim = (entry) => {
  const text = String(entry.logStream ?? "");
  return text.length <= MAX_SAVED_CHARS
    ? entry
    : { ...entry, logStream: "[... earlier output trimmed]\n" + text.slice(-MAX_SAVED_CHARS) };
};

export function saveHistory(byScope, storage) {
  try {
    const store = storage ?? globalThis.localStorage;
    if (!store) return false;
    const slim = {};
    for (const [scope, list] of Object.entries(byScope || {})) {
      if (Array.isArray(list) && list.length) slim[scope] = list.map(trim);
    }
    store.setItem(STORAGE_KEY, JSON.stringify(slim));
    return true;
  } catch {
    return false; // private window, quota, blocked storage: keep working without saving
  }
}

// Saved runs that had not finished are marked, never shown as still running.
export function loadHistory(storage, now = Date.now()) {
  try {
    const store = storage ?? globalThis.localStorage;
    const raw = store ? store.getItem(STORAGE_KEY) : null;
    const parsed = raw ? JSON.parse(raw) : {};
    const out = {};
    for (const [scope, list] of Object.entries(parsed || {})) {
      if (!Array.isArray(list)) continue;
      out[scope] = list
        .filter((item) => runId(item))
        .slice(0, HISTORY_LIMIT)
        .map((item) =>
          item.finishedAt == null
            ? {
                ...item,
                finishedAt: Math.max(Number(item.startedAt) || now, now),
                finalStatus: "reloaded",
                status: "unknown",
                logStream: String(item.logStream ?? "") + RELOAD_NOTE,
              }
            : item
        );
    }
    return out;
  } catch {
    return {};
  }
}

const pad = (n) => String(n).padStart(2, "0");

// "15:31:41 · NEW RELIC DEPLOY · success"
export function runLabel(entry) {
  const d = new Date(Number(entry.startedAt));
  const time = Number.isNaN(d.getTime())
    ? "--:--:--"
    : `${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
  const what = [entry.name, entry.action].filter(Boolean).join(" ");
  const state = entry.finishedAt == null ? "running" : entry.finalStatus || entry.status || "ended";
  return `${time} · ${what} · ${state}`;
}
