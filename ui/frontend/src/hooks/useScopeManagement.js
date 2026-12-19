import { useCallback, useState } from "react";
import usePlatform from "./usePlatform";
import { setScope as setBackendScope } from "../services/platformApi";

/*
 * Owns orchestration scope changes.
 *
 * Scope switching can take several seconds because the backend reconciles
 * the selected execution context before the UI commits the new scope.
 *
 * scopeSwitching is exposed so the UI can provide immediate feedback and
 * prevent concurrent scope changes while reconciliation is in progress.
 */

export default function useScopeManagement({
  containerList,
  domainScope,
  refresh,
}) {
  const { dispatch } = usePlatform();

  const [scopeSwitching, setScopeSwitching] = useState(false);
  const [pendingScope, setPendingScope] = useState(null);

  const containersRunning = containerList.length > 0;

  const handleScopeChange = useCallback(
    async (newScope) => {
      if (newScope === domainScope || scopeSwitching) {
        return;
      }

      setScopeSwitching(true);
      setPendingScope(newScope);

      try {
        // Don't trust containerList as-is here -- it is populated by a
        // background poll and can therefore be stale immediately before
        // a scope switch. Force one fresh, awaited check first.
        let currentContainers = containerList;

        if (typeof refresh === "function") {
          try {
            currentContainers = await refresh(true);
          } catch {
            currentContainers = containerList;
          }
        }

        if (currentContainers.length > 0) {
          const proceed = window.confirm(
            "Containers/pods are currently detected under this scope.\n\n" +
              "Switching now won't stop or destroy them — they'll keep running " +
              "under their original scope while the UI shows a different one, " +
              "until you switch back or tear them down.\n\n" +
              "Switch anyway?"
          );

          if (!proceed) {
            return;
          }
        }

        /*
         * Tell the backend before switching locally so the provider runtime
         * context is reconciled before anything else reacts to the new scope.
         *
         * A failed backend notification CANCELS the switch, so the UI never
         * shows a scope the backend (and therefore the scripts) is not using.
         */
        try {
          await setBackendScope(newScope);
        } catch (err) {
          // Never let the UI show a scope the backend did not accept: the
          // scripts read the persisted scope, so a silent local-only switch
          // makes every later action run against the wrong scope.
          console.error("[scope] backend did not accept scope change; staying on current scope:", err);
          window.alert(
            `Scope change to "${newScope}" failed: the backend could not save it.

` +
            `The UI will stay on "${domainScope}" so it matches what the platform uses.

` +
            `Details: ${err?.message || err}`
          );
          return;
        }

        dispatch({
          type: "SET_SCOPE",
          scope: newScope,
        });
      } finally {
        setPendingScope(null);
        setScopeSwitching(false);
      }
    },
    [
      containerList,
      dispatch,
      domainScope,
      refresh,
      scopeSwitching,
    ]
  );

  return {
    containersRunning,
    handleScopeChange,
    scopeSwitching,
    pendingScope,
  };
}
