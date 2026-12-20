import { useCallback, useEffect, useState } from "react";
import { fetchAssessmentScoreboard, resetAssessmentScoreboard } from "../services/scoreboardApi";

/**
 * Assessment scoreboard state.
 *
 * Responsibilities:
 *   - Fetch scoreboard data from the frontend service layer.
 *   - Own loading/error state.
 *   - Expose an explicit refresh operation.
 *
 * Assessment interpretation does NOT belong here. PASS, FAIL, UNKNOWN and
 * NOT_RUN are determined by the backend from runtime evidence.
 *
 * scoreboardScopes now captures the backend's own ordered scope list
 * (ui/backend/routes/scoreboard.go's scoreboardScopes -- confirmed this
 * session was expanded from a hardcoded 2 to all 6 real scopes:
 * docker/kubernetes/vm/aws/azure/gcp). The frontend renders columns from
 * this list rather than hardcoding scope names a second time.
 */
export default function useScoreboard() {
  const [scoreboard, setScoreboard] = useState([]);
  const [scoreboardScopes, setScoreboardScopes] = useState([]);
  const [scoreboardLoading, setScoreboardLoading] = useState(true);
  const [scoreboardError, setScoreboardError] = useState(null);

  // The request itself. It sets no state until the answer arrives, so the first load (loading starts as true) can run from an effect.
  const fetchScoreboard = useCallback(() => fetchAssessmentScoreboard()
    .then((payload) => {
      setScoreboard(payload.platforms);
      setScoreboardScopes(Array.isArray(payload.scopes) ? payload.scopes : []);
    })
    .catch((err) => {
      setScoreboard([]);
      setScoreboardScopes([]);

      setScoreboardError(
        err instanceof Error
          ? err.message
          : "Unable to retrieve assessment scoreboard."
      );
    })
    .finally(() => setScoreboardLoading(false)), []);

  // A refresh asked for by the user or by another action: show the loading state first.
  const refreshScoreboard = useCallback(() => {
    setScoreboardLoading(true);
    setScoreboardError(null);
    return fetchScoreboard();
  }, [fetchScoreboard]);

  useEffect(() => {
    fetchScoreboard();
  }, [fetchScoreboard]);

  const resetScoreboard = useCallback(async (filters) => {
    setScoreboardLoading(true);
    setScoreboardError(null);

    try {
      await resetAssessmentScoreboard(filters);
      await refreshScoreboard();
    } catch (err) {
      setScoreboardError(
        err instanceof Error
          ? err.message
          : "Unable to reset assessment scoreboard."
      );
      setScoreboardLoading(false);
    }
  }, [refreshScoreboard]);

  return {
    scoreboard,
    scoreboardScopes,
    scoreboardLoading,
    scoreboardError,
    refreshScoreboard,
    resetScoreboard,
  };
}
