import { PROXY_ORIGIN } from "../services/hosts"; // dbplat-same-host-api
/*
 * AI-generated refactor.
 * Extracted from App.jsx.
 * Owns teardown operations.
 */

export default function useTeardown({
  clearInventory,
  setActiveLogContext,
  setActiveTab,
  setTeardownCheckLoading,
  domainScope,
}) {
  const forceTeardownAll = () => {
    if (!window.confirm("[WARNING] Hard reset display registers?")) return;

    clearInventory();

    setActiveLogContext({
      type: "TEARDOWN",
      name: "SYSTEM",
      action: "FORCE",
      logStream: "Console registers flushed.",
    });

    setActiveTab("ACTIVITY");
  };

  const verifyTeardown = async () => {
    setTeardownCheckLoading(true);

    try {
      const response = await fetch(
        `${PROXY_ORIGIN}/api/verify-teardown`
      );

      const data = await response.json();

      const checks = Array.isArray(data.checks) ? data.checks : [];
      const lines = [
        `VERIFY TEARDOWN — ${(domainScope || "cloud").toUpperCase()}`,
        "",
        ...checks.map(
          (check) =>
            `${check.clean ? "✓" : "✗"} ${check.name}: ${check.detail}`
        ),
        "",
        data.allClean
          ? "✓ All clear — nothing found still running."
          : "✗ Resources are still present — review the checks above.",
      ];

      if (data.note) {
        lines.push("", data.note);
      }

      setActiveLogContext({
        type: "TEARDOWN",
        name: (domainScope || "cloud").toUpperCase(),
        action: "VERIFY",
        logStream: lines.join("\n"),
      });
      setActiveTab("ACTIVITY");
    } catch (err) {
      setActiveLogContext({
        type: "TEARDOWN",
        name: (domainScope || "cloud").toUpperCase(),
        action: "VERIFY",
        logStream: `[ERROR] Could not reach the verify-teardown endpoint: ${err.message}`,
      });
      setActiveTab("ACTIVITY");
    } finally {
      setTeardownCheckLoading(false);
    }
  };

  return {
    forceTeardownAll,
    verifyTeardown,
  };
}
