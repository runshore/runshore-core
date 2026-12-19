/*
 * Run timer for the ACTIVITY feed (dbplat-run-timer).
 *
 * One rule for every action the app runs and watches (cluster DEPLOY /
 * DESTROY, database and observability actions, registration, local
 * environment actions, on every scope): the activity entry carries
 * startedAt / finishedAt, the feed shows a live clock while it runs and
 * the total when it ends, and COPY LOG includes that line.
 *
 * Only entries marked `timed: true` get a timer; one-off messages
 * (container inspect, CLEAR, abort) do not.
 */

const runKey = (entry) => `${entry.type}|${entry.name}|${entry.action}`;

// Merge timing into a new activity entry, carrying the start time forward
// while the same run keeps updating the feed.
export function withRunTimer(prior, entry, now) {
  if (!entry || typeof entry !== "object" || !entry.timed) {
    return entry;
  }

  const key = runKey(entry);
  const sameRun =
    Boolean(prior) &&
    prior.timed === true &&
    prior.timerKey === key &&
    prior.finishedAt == null;

  const startedAt =
    entry.startedAt ?? (sameRun ? prior.startedAt : undefined) ?? now;

  const terminal =
    typeof entry.status === "string" && entry.status !== "running";

  return {
    ...entry,
    timerKey: key,
    startedAt,
    finishedAt: entry.finishedAt ?? (terminal ? now : undefined),
    finalStatus: entry.finalStatus ?? (terminal ? entry.status : undefined),
  };
}

// Stop the clock on the current entry (no-op if it is not timed or
// already stopped).
export function finishRunTimer(entry, finalStatus, now) {
  if (!entry || !entry.timed || entry.finishedAt != null) {
    return entry;
  }

  return { ...entry, finishedAt: now, finalStatus };
}

const pad = (n) => String(n).padStart(2, "0");

export function formatDuration(ms) {
  const total = Math.max(0, Math.floor((Number(ms) || 0) / 1000));
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = total % 60;

  if (h > 0) return `${h}h ${pad(m)}m ${pad(s)}s`;
  if (m > 0) return `${m}m ${pad(s)}s`;
  return `${s}s`;
}

function clock(ms) {
  const d = new Date(ms);
  return `${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
}

// One line, e.g.
//   "⏱ KUBERNETES DEPLOY · started 13:58:02 · running 4m 12s"
//   "⏱ KUBERNETES DEPLOY · started 13:58:02 · finished in 14m 32s"
export function runTimerLine(entry, now) {
  if (!entry || !entry.timed || entry.startedAt == null) {
    return "";
  }

  const label = [entry.name, entry.action].filter(Boolean).join(" ");
  const head = `⏱ ${label} · started ${clock(entry.startedAt)}`;

  if (entry.finishedAt == null) {
    return `${head} · running ${formatDuration(now - entry.startedAt)}`;
  }

  const took = formatDuration(entry.finishedAt - entry.startedAt);

  switch (entry.finalStatus) {
    case "success":
      return `${head} · finished in ${took}`;
    case "timeout":
      return `${head} · stopped watching after ${took} (still running in the background)`;
    case "error":
    case "failed":
      return `${head} · failed after ${took}`;
    default:
      return `${head} · ended after ${took}`;
  }
}
