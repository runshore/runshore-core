// hooks/usePlatformState.js -- runshore-platform-gate-v1
// Is the selected scope's platform up? Asks the backend (GET /api/v1/environment/state/:scope,
// read only) when the scope changes, when a Platform action (deploy, verify, ...) finishes,
// and every 20 seconds. Every workspace is blocked until ready is true.
import { useCallback, useEffect, useState } from "react";
import { BACKEND_ORIGIN } from "../services/hosts";

const EMPTY = { checked: false, ready: false, reason: "", context: "", nodes: "" };

export default function usePlatformState(scope, platformBusy) {
  const [state, setState] = useState({ ...EMPTY, scope: "" });

  const check = useCallback(async () => {
    if (!scope) return;
    try {
      const response = await fetch(`${BACKEND_ORIGIN}/api/v1/environment/state/${encodeURIComponent(scope)}`);
      const data = await response.json().catch(() => ({}));
      setState({
        scope,
        checked: true,
        ready: response.ok && Boolean(data.ready),
        reason: data.reason || data.error || "",
        context: data.context || "",
        nodes: data.nodes || "",
      });
    } catch {
      setState({ ...EMPTY, scope, checked: true, reason: "the RunShore backend is not answering" });
    }
  }, [scope]);

  // Checks run from timer callbacks (never directly in the effect body: react-hooks/set-state-in-effect).
  useEffect(() => {
    const first = setTimeout(check, 0);
    const timer = setInterval(check, 20000);
    return () => { clearTimeout(first); clearInterval(timer); };
  }, [check]);

  // A Platform action has just finished (deploy, verify, restart, shutdown, destroy): check at once.
  useEffect(() => {
    if (platformBusy) return undefined;
    const soon = setTimeout(check, 0);
    return () => clearTimeout(soon);
  }, [platformBusy, check]);

  // A result for another scope (just switched) counts as "not checked yet".
  return state.scope === scope ? { ...state, check } : { ...EMPTY, check };
}
