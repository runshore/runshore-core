/*
 * AI-generated refactor.
 * Extracted from App.jsx.
 * Owns clipboard operations for the activity log.
 */

import { runTimerLine } from "./runTimer"; // dbplat-run-timer

export default function useClipboard({
  activeLogContext,
  setCopyFeedback,
}) {
  const copyLogToClipboard = async () => {
    const log = activeLogContext?.logStream || "";
    const timer = runTimerLine(activeLogContext, Date.now());
    const text = timer ? `${timer}\n\n${log}` : log;

    try {
      await navigator.clipboard.writeText(text);
      setCopyFeedback(true);
      setTimeout(() => setCopyFeedback(false), 1500);
    } catch (err) {
      alert("[ERROR] Clipboard copy failed: " + err.message);
    }
  };

  return {
    copyLogToClipboard,
  };
}
