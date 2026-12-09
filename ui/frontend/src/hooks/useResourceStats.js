import { useState, useCallback, useRef } from "react";
import { PROXY_ORIGIN } from "../services/hosts"; // dbplat-same-host-api

// FINAL FALLBACK (prior session): after multiple confirmed-wrong theories
// (refreshTrigger unmount cycle, duplicate component render, key-prop
// forced remount -- all ruled out with direct evidence) for repeated
// network requests observed even after removing all interval/timeout-based
// polling, the actual remount trigger was never found.
//
// This version removes automatic fetching entirely, including the
// initial fetch-on-mount -- not just the interval. If something
// elsewhere is still remounting this component for reasons unknown,
// mounting alone now triggers NOTHING. The only way this hook ever
// makes a network request is an explicit call to refresh() (e.g. from
// a user clicking a Refresh button). This guarantees zero automatic
// network traffic regardless of the underlying remount cause, without
// needing to have actually found it.
//
// THIS SESSION: separately, "data appears then reverts to empty" was
// reported. refreshTrigger-driven unmount was directly ruled out (every
// caller of synchronizeDockerEnvironment passes showSilently=true, so
// setRefreshTrigger(true) is unreachable). The remaining, evidence-backed
// explanation is an out-of-order response race: nothing previously
// stopped two overlapping refresh() calls (e.g. a double-invoked click
// handler) from resolving out of order, letting a slower/earlier
// request's response overwrite a newer one. requestIdRef guards against
// that by only applying a response if it's still the most recent
// request issued. Also added cache: 'no-store' since 304 responses were
// observed for this endpoint in the Network panel, and this data is
// meant to always be live, not conditionally cached.
const STATS_FETCH_TIMEOUT_MS = 8000;

export default function useResourceStats({ domainScope }) {
  const [stats, setStats] = useState([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState(null);
  const [lastFetchedAt, setLastFetchedAt] = useState(null);

  const requestIdRef = useRef(0);

  const refresh = useCallback(async () => {
    const requestId = ++requestIdRef.current;

    setLoading(true);
    const controller = new AbortController();
    const timeoutId = setTimeout(() => controller.abort(), STATS_FETCH_TIMEOUT_MS);

    try {
      const response = await fetch(
        `${PROXY_ORIGIN}/api/stats/live?scope=${encodeURIComponent(domainScope || "kubernetes")}`,
        {
          signal: controller.signal,
          cache: "no-store",
        }
      );
      const data = await response.json();

      // Ignore this response if a newer refresh() has since been issued --
      // prevents a slower/earlier request from overwriting a newer result.
      if (requestId !== requestIdRef.current) {
        return;
      }

      if (data.success && Array.isArray(data.stats)) {
        setStats(data.stats);
        console.log(`[STATS-DEBUG] requestId=${requestId} setting stats, length=${data.stats.length}`);
        setError(null);
        setLastFetchedAt(new Date());
      } else {
        console.log(`[STATS-DEBUG] requestId=${requestId} setting ERROR:`, data.error);
        setError(data.error || "Unknown error fetching stats");
      }
    } catch (err) {
      if (requestId !== requestIdRef.current) {
        return;
      }

      if (err.name === "AbortError") {
        console.warn(`[stats] fetch timed out for scope=${domainScope}`);
      } else {
        console.warn("[stats] fetch failed:", err);
      }
      setError(err.message || "Failed to fetch stats");
    } finally {
      clearTimeout(timeoutId);

      if (requestId === requestIdRef.current) {
        setLoading(false);
      }
    }
  }, [domainScope]);

  return { stats, loading, error, lastFetchedAt, refresh };
}
