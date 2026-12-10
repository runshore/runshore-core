import { useEffect, useState } from "react";
import usePlatform from "./usePlatform";
import { confirmCloudDeploy } from "../components/shared/cloudDeployConfirm"; // runshore-cloud-deploy-confirm-v1
import {
  executeAction,
  fetchExecutionPlan,
  pollExecutionStatus,
} from "../services/platformApi";
import { withRunTimer, finishRunTimer } from "./runTimer"; // dbplat-run-timer
import { markDeployOutcome } from "../components/deployOutcome"; // runshore-deploy-state-v1
import { recordEntry, updateEntry, loadHistory, saveHistory, runId } from "./activityHistory"; // dbplat-activity-history

const EMPTY_ACTIVITY = { current: null, history: [], selected: null };
import { PROXY_ORIGIN } from "../services/hosts"; // dbplat-same-host-api
import { toolUsers, toolInUseMessage } from "../components/shared/toolUsers"; // runshore-shared-tools (G6)

// dbplat-single-run: one action at a time, decided synchronously. React state
// (pipelineStatus) only updates on the next render, so a fast double click on
// CONFIRM used to start the same action twice; the copy that failed first then
// set the UI back to IDLE while the real run was still going.
let pipelineInFlight = false;
// dbplat-single-run-modal: a plan is being fetched for the confirm window. Extra
// clicks meanwhile are ignored, and a plan that arrives after an action has
// started does not reopen the window (seen 27 Oct: the window came back after
// DEPLOY had started, and its Confirm did nothing).
let planLoading = false;

// dbplat-local-capacity: on the local cluster, DEPLOY warns (never blocks) when
// another database or monitoring tool is already deployed or the cluster is
// nearly full; the confirm window then offers "Deploy anyway".
const LOCAL_CAPACITY_URL = `${PROXY_ORIGIN}/api/kubernetes/capacity`;

async function fetchLocalLoad(targetName) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 6000);
  try {
    const response = await fetch(`${LOCAL_CAPACITY_URL}?scope=kubernetes`, { signal: controller.signal });
    const data = await response.json();
    if (!response.ok || !data.success) return null;
    const self = String(targetName || "").toLowerCase().replace(/\s+/g, "").replace(/^postgresql$/, "postgres");
    const others = (data.deployed || []).filter((item) => item.id !== self);
    const high = data.cpu_pct >= data.warn_reserved_pct || data.mem_pct >= data.warn_reserved_pct;
    return { ...data, others, high, warn: others.length > 0 || high };
  } catch {
    return null; // capacity unknown: no warning, DEPLOY works as before
  } finally {
    clearTimeout(timer);
  }
}

export function isPipelineInFlight() {
  return pipelineInFlight;
}

export default function usePipeline({
  setActiveTab,
  targetIsDeployed,
  synchronizeDockerEnvironment,
  checkWorkloadStatus,
}) {
  const { state, dispatch } = usePlatform();

  const domainScope = state.scope;

  const selectedDB = state.database.selected;
  const selectedTool = state.observability.selected;

  const dbAction = state.database.action;
  const obsAction = state.observability.action;

  const workloadStatus = state.workload.status;

  const pipelineStatus = state.pipeline.status;

  const setPipelineStatus = (status) =>
    dispatch({
      type: "SET_PIPELINE",
      pipeline: {
        status,
      },
    });

  const [modalActive, setModalActive] = useState(false);
  const [pendingTask, setPendingTask] = useState(null);
  const [clusterConfirmInput, setClusterConfirmInput] = useState("");

  // dbplat-activity-history: per scope, the current run, every earlier run (newest
  // first, saved in this browser) and the run picked in ACTIVITY, if any.
  const [activity, setActivity] = useState(() => {
    const restored = {};
    for (const [scope, history] of Object.entries(loadHistory())) {
      restored[scope] = { current: history[0] ?? null, history, selected: null };
    }
    return restored;
  });

  useEffect(() => {
    const timer = setTimeout(() => {
      saveHistory(
        Object.fromEntries(
          Object.entries(activity).map(([scope, value]) => [scope, value.history])
        )
      );
    }, 1000);
    return () => clearTimeout(timer);
  }, [activity]);

  const scopeActivity = activity[domainScope] ?? EMPTY_ACTIVITY;
  const logHistory = scopeActivity.history;
  const selectedRunKey = scopeActivity.selected;
  const activeLogContext =
    (selectedRunKey && logHistory.find((item) => runId(item) === selectedRunKey)) ||
    scopeActivity.current;

  const selectActivityRun = (key) => {
    const scope = domainScope;
    setActivity((previous) => ({
      ...previous,
      [scope]: { ...(previous[scope] ?? EMPTY_ACTIVITY), selected: key || null },
    }));
  };

  // dbplat-run-timer: timed entries keep their start time while the same
  // run updates the feed, so ACTIVITY can show a live clock and the total.
  const setActiveLogContext = (entry) => {
    const scope = domainScope;

    // Clear means clear this scope's Activity feed, including its saved run
    // history. Previously null was passed through withRunTimer/recordEntry,
    // which left the persisted history intact and restored the old run on reload.
    if (entry == null) {
      const cleared = { ...activity, [scope]: EMPTY_ACTIVITY };
      setActivity(cleared);
      // Persist synchronously so an immediate Refresh App/browser reload cannot
      // bring the cleared entries back. Other scopes' history is preserved.
      saveHistory(
        Object.fromEntries(
          Object.entries(cleared).map(([name, value]) => [name, value.history])
        )
      );
      return;
    }

    setActivity((previous) => {
      const value = previous[scope] ?? EMPTY_ACTIVITY;
      const current = withRunTimer(value.current, entry, Date.now());
      // A new run shows the newest run again.
      const newRun = !current || runId(current) !== runId(value.current);
      return {
        ...previous,
        [scope]: {
          current,
          history: recordEntry(value.history, current),
          selected: newRun ? null : value.selected,
        },
      };
    });
  };

  const setTimedLog = (entry) =>
    setActiveLogContext({ ...entry, timed: true });

  const finishRunLog = (finalStatus) => {
    const scope = domainScope;
    setActivity((previous) => {
      const value = previous[scope];
      if (!value) return previous;
      const current = finishRunTimer(value.current, finalStatus, Date.now());
      return current === value.current
        ? previous
        : { ...previous, [scope]: { ...value, current, history: updateEntry(value.history, current) } };
    });
  };

  const normalizeTargetId = (name) => {
    const value = String(name || "").toLowerCase();
    return value === "postgresql" ? "postgres" : value;
  };

  const MAX_POLL_RETRIES = 3;
  const POLL_RETRY_DELAY_MS = 2000;

  // Returns the final status string once polling stops:
  //   - the backend's own terminal status (e.g. "success", "failed") on normal completion
  //   - "timeout" if the operation is still running after 2 hours (the log is kept)
  //   - "error" if the backend stayed unreachable for MAX_POLL_RETRIES consecutive attempts
  // Callers should only treat a return value of "success" as a genuine successful
  // completion.
  const pollUntilComplete = async (
    executionId,
    type,
    targetName,
    targetAction
  ) => {
    let consecutiveFailures = 0;

    // dbplat-keep-log: the activity log is never cleared; long steps get a note
    // added under the output and the screen keeps watching.
    const startedAt = Date.now();
    // dbplat-run-timer: prefer the backend's own start time once known
    // (it survives a page reload of the watcher).
    let serverStartedAt;
    const setRunLog = (entry) =>
      setTimedLog(
        serverStartedAt ? { ...entry, startedAt: serverStartedAt } : entry
      );
    const NOTE_AFTER_MS = 10 * 60 * 1000;
    const STOP_WATCHING_AFTER_MS = 2 * 60 * 60 * 1000;
    let lastOutput = "";
    const elapsedMinutes = () => Math.floor((Date.now() - startedAt) / 60000);
    const withNote = (note) => (lastOutput ? `${lastOutput}\n\n${note}` : note);

    while (true) {
      if (Date.now() - startedAt > STOP_WATCHING_AFTER_MS) {
        setRunLog({
          type,
          name: targetName,
          action: targetAction,
          logStream: withNote(
            `[WARN] Still running after ${elapsedMinutes()} minutes. ` +
              `The screen has stopped watching, but the operation carries on ` +
              `in the background -- check ${targetName}'s real status directly.`
          ),
        });
        return "timeout";
      }

      await new Promise((resolve) => setTimeout(resolve, 4000));

      let result;

      try {
        result = await pollExecutionStatus(executionId);
        if (result && result.started_at) {
          const parsed = Date.parse(result.started_at);
          if (!Number.isNaN(parsed)) serverStartedAt = parsed;
        }
        consecutiveFailures = 0;
      } catch (error) {
        consecutiveFailures += 1;

        if (consecutiveFailures < MAX_POLL_RETRIES) {
          setRunLog({
            type,
            name: targetName,
            action: targetAction,
            logStream:
              withNote(
                `[WARN] Lost contact with backend ` +
                  `(attempt ${consecutiveFailures}/${MAX_POLL_RETRIES}) ` +
                  `— the operation is likely still running in the background. ` +
                  `Retrying...`
              ),
          });

          await new Promise((resolve) =>
            setTimeout(resolve, POLL_RETRY_DELAY_MS)
          );

          continue;
        }

        const message =
          error instanceof Error ? error.message : String(error);

        setRunLog({
          type,
          name: targetName,
          action: targetAction,
          logStream:
            withNote(
              `[EXECUTION ERROR] ${message}\n` +
                `[INFO] The underlying process may still be running in ` +
                `the background — check ${targetName}'s real status directly ` +
                `if unsure.`
            ),
        });

        return "error";
      }

      lastOutput = result.output || lastOutput || `[INFO] ${result.status}...`;

      setRunLog({
        type,
        name: targetName,
        action: targetAction,
        logStream:
          result.status === "running" && Date.now() - startedAt > NOTE_AFTER_MS
            ? withNote(
                `[INFO] Still running after ${elapsedMinutes()} minutes -- still watching. ` +
                  `Some first-time steps take longer (for example building the Sybase ` +
                  `image from your SAP installer).`
              )
            : lastOutput,
      });

      if (result.status !== "running") {
        return result.status;
      }
    }
  };

  const executeDirectTask = async (
    type,
    targetName,
    targetAction,
    databaseOverride = "",
    targetOverride = ""
  ) => {
    if (pipelineInFlight) return; // dbplat-single-run
    pipelineInFlight = true;
    setPipelineStatus("RUNNING");
    setActiveTab("ACTIVITY");
    // runshore-deploy-state-v1: a new DEPLOY or DESTROY clears the database's last "Failed".
    if (type === "DATABASE" && (targetAction === "DEPLOY" || targetAction === "DESTROY")) {
      markDeployOutcome(targetName, false);
    }

    setTimedLog({
      type,
      name: targetName,
      action: targetAction,
      logStream:
        `[INFO] Running ${targetName} -- ` +
        `output appears below as it runs.`,
    });

    let targetId = targetOverride
      ? String(targetOverride).toLowerCase()
      : String(targetName).toLowerCase();

    if (!targetOverride && targetName === "POSTGRESQL") {
      targetId = "postgres";
    }

    let timerStatus = "error"; // dbplat-run-timer

    const MAX_CONNECTION_RETRIES = 3;
    const RETRY_DELAY_MS = 2000;

    const executeActionWithRetry = async (payload) => {
      let lastError;

      for (
        let attempt = 1;
        attempt <= MAX_CONNECTION_RETRIES;
        attempt++
      ) {
        try {
          return await executeAction(payload);
        } catch (error) {
          lastError = error;

          if (
            error?.status !== 502 ||
            attempt === MAX_CONNECTION_RETRIES
          ) {
            throw error;
          }

          setTimedLog({
            type,
            name: targetName,
            action: targetAction,
            logStream:
              `[WARN] Backend unreachable ` +
              `(attempt ${attempt}/${MAX_CONNECTION_RETRIES}) ` +
              `— retrying in ${RETRY_DELAY_MS / 1000}s...`,
          });

          await new Promise((resolve) =>
            setTimeout(resolve, RETRY_DELAY_MS)
          );
        }
      }

      throw lastError;
    };

    try {
      const data = await executeActionWithRetry({
        type,
        target: targetId,
        database: String(databaseOverride || selectedDB || "").toLowerCase(),
        action: targetAction,
        scope: domainScope,
      });

      if (data.execution_id) {
        setTimedLog({
          type,
          name: targetName,
          action: targetAction,
          logStream:
            `[INFO] ${data.message || "Execution started."}\n` +
            `[INFO] Log: ${data.log || "n/a"}`,
        });

        const finalStatus = await pollUntilComplete(
          data.execution_id,
          type,
          targetName,
          targetAction
        );

        timerStatus = finalStatus;

        // Once a DEPLOY genuinely succeeds, move the relevant ACTION
        // dropdown off "DEPLOY" so the panel doesn't strand the user on
        // a permanently disabled "ALREADY DEPLOYED" button. Applies to
        // both the Database and Observability/Registration panels, since
        // both route through this same function.
        if (targetAction === "DEPLOY" && finalStatus === "success") {
          dispatch({
            type: type === "DATABASE" ? "SET_DATABASE" : "SET_OBSERVABILITY",
            [type === "DATABASE" ? "database" : "observability"]: {
              action: "VALIDATE",
            },
          });
        }
      } else {
        setTimedLog({
          type,
          name: targetName,
          action: targetAction,
          logStream: data.output || "No logs found.",
        });
        timerStatus = "success";
      }
    } catch (error) {
      const message =
        error instanceof Error ? error.message : String(error);

      setTimedLog({
        type,
        name: targetName,
        action: targetAction,
        logStream: `[EXECUTION ERROR] ${message}`,
      });
    } finally {
      pipelineInFlight = false; // dbplat-single-run
      finishRunLog(timerStatus);
      // runshore-deploy-state-v1: remember a failed DEPLOY (shown as Failed until the next DEPLOY/DESTROY).
      if (type === "DATABASE" && targetAction === "DEPLOY") {
        markDeployOutcome(targetName, timerStatus !== "success");
      }
      setPipelineStatus("IDLE");
      await synchronizeDockerEnvironment(true);
      await checkWorkloadStatus(databaseOverride || targetName);
    }
    return timerStatus;
  };

  // DEMO row actions use the same execution, activity-log and status-polling
  // machinery as the main Operations panel. Test maps to the existing VALIDATE
  // registration route; no second runner or polling loop is introduced.
  const runDemoRegistrationAction = async ({ database, tool, action }) => {
    const operations = { Test: "VALIDATE", Register: "REGISTER", Unregister: "UNREGISTER" };
    const operation = operations[action];
    const db = String(database || "").trim().toLowerCase();
    const collector = String(tool || "").trim().toLowerCase();
    if (!db || !collector || !operation) return "error";
    if (pipelineInFlight || pipelineStatus === "RUNNING") return "busy";

    return executeDirectTask(
      "REGISTRATION",
      `${db.toUpperCase()} / ${collector.toUpperCase()}`,
      operation,
      db,
      collector
    );
  };

  // runshore-tool-guard-v1: start (DEPLOY) or stop (DESTROY) one observability tool from the
  // Registration panel, through the same runner, Activity log and status polling as Monitor.
  // A tool must be running before a database can be registered with it.
  const runObservabilityToolAction = async ({ tool, action }) => {
    const operations = { Start: "DEPLOY", Stop: "DESTROY" };
    const operation = operations[action];
    const collector = String(tool || "").trim().toLowerCase();
    if (!collector || !operation) return "error";
    if (pipelineInFlight || pipelineStatus === "RUNNING") return "busy";
    if (operation === "DESTROY") { // runshore-shared-tools (G6)
      const users = await toolUsers(collector);
      if (users === null || users.length) return "in_use";
    }
    return executeDirectTask("OBSERVABILITY", collector.toUpperCase(), operation, "", collector);
  };

  const interceptPipeline = async (
    type,
    targetName,
    targetAction
  ) => {
    if (targetName === "NONE") {
      alert(
        "[BLOCKED] Choose an infrastructure component target node."
      );
      return;
    }

    if (pipelineInFlight || planLoading) return; // dbplat-single-run, dbplat-single-run-modal

    // runshore-shared-tools (G6): a tool another workspace's databases report to is not destroyed.
    if (type === "OBSERVABILITY" && targetAction === "DESTROY") {
      const users = await toolUsers(targetName);
      if (users === null || users.length) {
        alert(`[BLOCKED] ${toolInUseMessage(targetName, users)}`);
        return;
      }
    }

    let plan = null;

    if (
      type === "DATABASE" &&
      ["DEPLOY", "DESTROY", "VALIDATE"].includes(targetAction)
    ) {
      planLoading = true;
      try {
        plan = await fetchExecutionPlan(
          normalizeTargetId(targetName),
          targetAction,
          domainScope
        );
      } finally {
        planLoading = false;
      }
      if (pipelineInFlight) return; // an action started meanwhile: no window
    }

    let localLoad = null; // dbplat-local-capacity
    if (
      domainScope === "kubernetes" &&
      targetAction === "DEPLOY" &&
      (type === "DATABASE" || type === "OBSERVABILITY") &&
      !["KUBERNETES", "INFRASTRUCTURE"].includes(targetName)
    ) {
      planLoading = true;
      try {
        localLoad = await fetchLocalLoad(targetName);
      } finally {
        planLoading = false;
      }
      if (pipelineInFlight) return; // an action started meanwhile: no window
    }

    setPendingTask({
      type,
      name: targetName,
      action: targetAction,
      plan,
      localLoad,
    });

    setClusterConfirmInput("");
    setModalActive(true);
  };

  const handleDatabaseExecution = (requestedAction = dbAction) => {
    if (pipelineStatus === "RUNNING" || pipelineInFlight) {
      alert(
        "[BLOCKED] Another platform activity is already running. " +
        "Wait for the current operation to finish."
      );
      return;
    }

    if (
      workloadStatus === "RUNNING" &&
      requestedAction !== "STOP WORKLOAD" &&
      requestedAction !== "VALIDATE" &&
      requestedAction !== "ASSESSMENT" &&
      requestedAction !== "INSIGHTS" && // dbplat-insights
      requestedAction !== "FAILOVER" && // dbplat-tests-under-load
      requestedAction !== "DEPLOY REPLICA" // dbplat-tests-under-load
    ) {
      alert(
        "[BLOCKED] A database workload is currently running. " +
        "Stop the workload before executing another database operation."
      );
      return;
    }

    if (
      workloadStatus !== "RUNNING" &&
      requestedAction === "STOP WORKLOAD"
    ) {
      alert(
        "[BLOCKED] No database workload is currently running."
      );
      return;
    }

    interceptPipeline(
      "DATABASE",
      selectedDB,
      requestedAction
    );
  };

  const handleObservabilityExecution = (
    requestedAction = obsAction
  ) => {
    if (selectedTool === "NONE") return;

    if (pipelineStatus === "RUNNING" || pipelineInFlight) {
      alert(
        "[BLOCKED] A pipeline is already running. Multiple concurrent actions can conflict with each other server-side — wait for the current one to finish."
      );
      return;
    }

    const type =
      requestedAction === "REGISTER" ||
      requestedAction === "UNREGISTER"
        ? "REGISTRATION"
        : "OBSERVABILITY";

    interceptPipeline(
      type,
      selectedTool,
      requestedAction
    );
  };

  const abortPipelineTask = () => {
    if (!pendingTask) return;

    setActiveLogContext({
      type: "ABORT",
      name: pendingTask.name,
      action: pendingTask.action,
      logStream:
        `[OPERATIONAL LOG]\n` +
        `[INFO] Action aborted by operator.`,
    });

    setModalActive(false);
    setPendingTask(null);
    setActiveTab("ACTIVITY");
  };

  const executePipelineTask = async () => {
    if (!pendingTask) return;
    if (pipelineInFlight) { // dbplat-single-run: close the window and say why
      setModalActive(false);
      setPendingTask(null);
      alert(
        "[BLOCKED] Another platform activity is already running. " +
        "Wait for the current operation to finish."
      );
      return;
    }

    const {
      type,
      name: targetName,
      action: targetAction,
    } = pendingTask;

    // runshore-cloud-deploy-confirm-v1: on AWS, Azure or GCP, type the cloud's name first; the window stays open if not
    if (String(targetAction).toUpperCase() === "DEPLOY" &&
        !confirmCloudDeploy(domainScope, `Deploy ${targetName}`)) {
      return;
    }

    if (pendingTask.localLoad?.warn) {
      // dbplat-local-capacity: record "Deploy anyway" so Ask AI can explain later resource failures
      fetch(`${LOCAL_CAPACITY_URL}/override`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          target: targetName,
          action: targetAction,
          already_deployed: pendingTask.localLoad.others.map((item) => item.name),
          cpu_pct: pendingTask.localLoad.cpu_pct,
          mem_pct: pendingTask.localLoad.mem_pct,
        }),
      }).catch(() => {});
    }

    setModalActive(false);
    setPendingTask(null);

    executeDirectTask(
      type,
      targetName,
      targetAction
    );
  };

  return {
    pipelineStatus,
    modalActive,
    pendingTask,
    clusterConfirmInput,
    setClusterConfirmInput,
    activeLogContext,
    setActiveLogContext,
    logHistory, // dbplat-activity-history
    selectedRunKey,
    selectActivityRun,
    interceptPipeline,
    handleDatabaseExecution,
    handleObservabilityExecution,
    runDemoRegistrationAction,
    runObservabilityToolAction,
    abortPipelineTask,
    executePipelineTask,
  };
}
