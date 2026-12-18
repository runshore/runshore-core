import React, { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { runTimerLine } from "../hooks/runTimer"; // dbplat-run-timer
import { runId, runLabel } from "../hooks/activityHistory"; // dbplat-activity-history
import ContainersTab from "./ContainersTab";
import AskAiTab from "./AskAiTab";
import LearnTab from "./LearnTab"; // dbplat-learn
import DiagnosticsView from "./DiagnosticsView"; // dbplat-diagnostics-find
import InsightsView from "./InsightsView"; // dbplat-insights-charts
import ScoreboardTimings from "./ScoreboardTimings"; // dbplat-scoreboard-timings
import useCollapsed from "./shared/useCollapsed"; // runshore-collapse-panels
import { CollapseButton } from "./shared/CollapsibleSection"; // runshore-collapse-end (was missing: Demo crashed)
import useResourceStats from "../hooks/useResourceStats";
import { databaseRunsOn, LOCAL_ONLY_NOTE, ON_REQUEST_LABEL } from "../hooks/scopeSupport"; // dbplat-sybase-local-only

const TABS = [
  "ACTIVITY",
  "CONTAINERS",
  "SCOREBOARD",
  "RESOURCES",
  "ASK AI",
  "LEARN",
  // runshore-apps-panel: Apps is a panel in DEMO's right-hand column now (above Platform status)
];
import { PROXY_ORIGIN } from "../services/hosts"; // dbplat-same-host-api

// dbplat-run-timer: live clock while an action runs, total when it ends.
function RunTimer({ entry }) {
  const running = Boolean(
    entry && entry.timed && entry.startedAt != null && entry.finishedAt == null
  );
  const [now, setNow] = useState(() => Date.now());

  useEffect(() => {
    if (!running) return undefined;
    const id = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(id);
  }, [running]);

  const line = runTimerLine(entry, now);
  if (!line) return null;

  const failed = ["error", "failed"].includes(entry.finalStatus);

  return (
    <div
      style={{
        position: "sticky",
        top: 0,
        zIndex: 1,
        background: "#212633",
        borderBottom: "1px solid #313742",
        padding: "4px 0 6px",
        marginBottom: "8px",
        fontSize: "11px",
        fontWeight: 500,
        color: running ? "#FBBF24" : failed ? "#F87171" : "#34D399",
      }}
    >
      {line}
    </div>
  );
}

function ActivityView({ activeLogContext }) {
  if (!activeLogContext) {
    return "Waiting for operator activity...";
  }

  if (activeLogContext.action === "DIAGNOSTICS") { // dbplat-diagnostics-find: search built in
    return <DiagnosticsView entry={activeLogContext} />;
  }

  if (activeLogContext.action === "INSIGHTS" || String(activeLogContext.logStream || "").includes("\nINSIGHTS_CHART ")) { // dbplat-insights-charts
    return <InsightsView entry={activeLogContext} />;
  }

  return (
    <div
      style={{
        whiteSpace: "pre-wrap",
        fontFamily:
          '"SF Mono","JetBrains Mono","Fira Code","Cascadia Code",Consolas,Menlo,monospace',
        fontSize: "11px",
        lineHeight: "1.5",
      }}
    >
      <RunTimer entry={activeLogContext} />
      {activeLogContext.logStream}
    </div>
  );
}


// Cloud Inventory progress belongs inside the Activity panel rather than
// above the dashboard. It uses the existing backend progress state unchanged.
function CloudInventoryProgressView({ progress }) {
  if (!progress) return null;

  const status = progress.status;
  const checks = Array.isArray(progress.checks) ? progress.checks : [];

  const statusLabel =
    status === "running" ? "IN PROGRESS" :
    status === "clean" ? "COMPLETE · NO MATCHING RESOURCES" :
    status === "resources_found" ? "COMPLETE · RESOURCES FOUND" :
    status === "audit_error" ? "AUDIT INCOMPLETE" : "PENDING";

  const statusColor =
    status === "audit_error" ? "#F87171" :
    status === "running" ? "#F59E0B" :
    status === "clean" ? "#34D399" :
    status === "resources_found" ? "#FBBF24" : "#A4AAB3";

  return (
    <section
      aria-label={`${String(progress.provider).toUpperCase()} resource inventory progress`}
      aria-live="polite"
      style={{
        width: "100%",
        boxSizing: "border-box",
        marginBottom: "10px",
        padding: "8px 10px",
        backgroundColor: "#22252F",
        border: "1px solid #3B414C",
        borderRadius: "5px",
        fontSize: "10px",
      }}
    >
      <div
        style={{
          display: "flex",
          justifyContent: "space-between",
          alignItems: "center",
          gap: "10px",
          marginBottom: "5px",
          paddingBottom: "6px",
          borderBottom: "1px solid #313742",
        }}
      >
        <strong style={{ color: "#E5E7EB", fontSize: "11px" }}>
          {String(progress.provider).toUpperCase()} resource inventory
        </strong>

        <span
          style={{
            color: statusColor,
            fontSize: "10px",
            fontWeight: 500,
            whiteSpace: "nowrap",
          }}
        >
          {statusLabel}
        </span>
      </div>

      {checks.map((check, index) => {
        const pending = check.state === "pending";
        const checking = check.state === "checking";
        const failed = check.state === "error";

        const badgeStyle = checking
          ? { color: "#F59E0B", backgroundColor: "#422D12" }
          : failed
            ? { color: "#F87171", backgroundColor: "#451F25" }
            : check.state === "completed"
              ? { color: "#22C55E", backgroundColor: "#102F23" }
              : { color: "#D1D5DB", backgroundColor: "#30343B" };

        const badgeText = checking
          ? "Checking…"
          : failed
            ? "Audit error"
            : check.state === "completed"
              ? (check.count > 0
                  ? `Checked · ${check.count} found`
                  : "Checked · none found")
              : "Pending";

        return (
          <div
            key={check.key}
            title={check.error || check.name}
            style={{
              minHeight: "24px",
              display: "flex",
              alignItems: "center",
              justifyContent: "space-between",
              gap: "10px",
              borderBottom: index === checks.length - 1
                ? "none"
                : "1px solid #313742",
            }}
          >
            <span
              style={{
                color: pending ? "#A4AAB3" : failed ? "#FCA5A5" : "#E5E7EB",
                fontWeight: pending ? 400 : 600,
              }}
            >
              {check.name}
            </span>

            <span
              style={{
                ...badgeStyle,
                flex: "none",
                padding: "3px 7px",
                borderRadius: "12px",
                fontSize: "10px",
                whiteSpace: "nowrap",
              }}
            >
              {badgeText}
            </span>
          </div>
        );
      })}
    </section>
  );
}

function formatPlatformName(platform) {
  const value = String(platform || "").toLowerCase();

  switch (value) {
    case "postgres":
      return "PostgreSQL";
    case "mysql":
      return "MySQL";
    case "mongodb":
      return "MongoDB";

    case "sybase":
      return "Sybase";
    default:
      return platform;
  }
}

// Real, confirmed bug this session: the scoreboard table only ever
// rendered two hardcoded columns (Docker, Kubernetes) via
// entry.docker / entry.kubernetes -- structurally incapable of
// showing vm/aws/azure/gcp results regardless of what the backend
// returned, even after a real, successful GCP assessment produced
// genuine evidence (5/5 PASS). The backend itself was ALSO hardcoded
// to only two scopes (fixed separately, same session) -- both layers
// needed fixing together.
//
// formatScopeName mirrors formatPlatformName's role but for the
// scope/runtime axis -- the backend sends lowercase scope ids
// (docker/kubernetes/vm/aws/azure/gcp), matching
// ui/backend/scope/manager.go's model.Provider vocabulary.
function formatScopeName(scope) {
  const value = String(scope || "").toLowerCase();

  switch (value) {
    case "aws":
      return "AWS";
    case "gcp":
      return "GCP";
    case "azure":
      return "Azure";
    case "docker":
      return "Docker";
    case "kubernetes":
      return "Kubernetes";
    default:
      return scope;
  }
}

function statusColor(status) {
  switch (String(status || "").toUpperCase()) {
    case "PASS":
      return "#10B981";
    case "FAIL":
      return "#EF4444";
    case "UNKNOWN":
      return "#F59E0B";
    case "NOT_RUN":
      return "#A4AAB3";
    default:
      return "#A4AAB3";
  }
}

function StatusCell({ result, notApplicable }) {
  if (notApplicable) {
    return (
      <td
        style={{
          padding: "8px 6px",
          borderBottom: "1px solid #313742",
          textAlign: "center",
          opacity: 0.35,
        }}
        title={LOCAL_ONLY_NOTE}
      >
        <span
          style={{
            display: "inline-block",
            padding: "3px 8px",
            borderRadius: "10px",
            fontSize: "11px",
            fontWeight: "bold",
            color: "#767E89",
            border: "1px dashed #59616B",
            cursor: "help",
          }}
        >
          {ON_REQUEST_LABEL}
        </span>
      </td>
    );
  }

  const status = result?.status || "UNKNOWN";

  return (
    <td
      style={{
        padding: "8px 6px",
        borderBottom: "1px solid #313742",
        textAlign: "center",
      }}
      title={result?.result_file || undefined}
    >
      <span
        style={{
          display: "inline-block",
          padding: "3px 8px",
          borderRadius: "10px",
          fontSize: "11px",
          fontWeight: "bold",
          color: statusColor(status),
          backgroundColor: `${statusColor(status)}22`,
          border: `1px solid ${statusColor(status)}55`,
          cursor: result?.result_file ? "help" : "default",
        }}
      >
        {status}
      </span>
    </td>
  );
}
function ScoreboardView({
  scoreboard,
  scoreboardScopes,
  scoreboardLoading,
  scoreboardError,
  refreshScoreboard,
  resetScoreboard,
}) {
  if (scoreboardLoading) {
    return (
      <div
        style={{
          color: "#A4AAB3",
          padding: "12px",
        }}
      >
        Loading assessment scoreboard...
      </div>
    );
  }

  if (scoreboardError) {
    return (
      <div
        style={{
          padding: "12px",
        }}
      >
        <div
          style={{
            color: "#EF4444",
            marginBottom: "12px",
          }}
        >
          [ERROR] {scoreboardError}
        </div>

        <button
          type="button"
          onClick={refreshScoreboard}
          style={{
            background: "#313742",
            border: "1px solid #313742",
            color: "#A4AAB3",
            padding: "7px 12px",
            cursor: "pointer",
            fontFamily: "inherit",
            fontSize: "11px",
          }}
        >
          RETRY
        </button>
      </div>
    );
  }

  if (!Array.isArray(scoreboard) || scoreboard.length === 0) {
    return (
      <div
        style={{
          color: "#A4AAB3",
          padding: "12px",
        }}
      >
        No assessment results discovered.
      </div>
    );
  }

  const columns =
    Array.isArray(scoreboardScopes) && scoreboardScopes.length > 0
      ? scoreboardScopes
      : ["kubernetes", "aws", "azure", "gcp"]; // dbplat-docker-hidden

  return (
    <div
      style={{
        fontFamily:
          '"SF Mono","JetBrains Mono","Fira Code","Cascadia Code",Consolas,Menlo,monospace',
        fontSize: "11px",
      }}
    >
      <div
        style={{
          display: "flex",
          justifyContent: "space-between",
          alignItems: "center",
          marginBottom: "12px",
        }}
      >
        <div>
          <div
            style={{
              color: "#F9FAFB",
              fontWeight: "bold",
            }}
          >
            Database Assessment Scoreboard
          </div>

          <div
            style={{
              color: "#A4AAB3",
              fontSize: "11px",
              marginTop: "3px",
            }}
          >
            Evidence-driven assessment status by runtime
          </div>
        </div>

        <button
          type="button"
          onClick={refreshScoreboard}
          style={{
            background: "#313742",
            border: "1px solid #313742",
            color: "#A4AAB3",
            padding: "7px 12px",
            cursor: "pointer",
            fontFamily: "inherit",
            fontSize: "11px",
          }}
        >
          Refresh
        </button>
        <button
          type="button"
          onClick={() => {
            if (
              window.confirm(
                "This permanently deletes ALL assessment evidence for every database and scope. This cannot be undone. Continue?"
              )
            ) {
              resetScoreboard();
            }
          }}
          style={{
            background: "#313742",
            border: "1px solid #EF4444",
            color: "#EF4444",
            padding: "7px 12px",
            cursor: "pointer",
            fontFamily: "inherit",
            fontSize: "11px",
            marginLeft: "8px",
          }}
        >
          Reset
        </button>
      </div>

      <div
        style={{
          border: "1px solid #313742",
        }}
      >
        <table
          style={{
            width: "100%",
            borderCollapse: "collapse",
            textAlign: "left",
          }}
        >
          <thead>
            <tr
              style={{
                background: "#181C24",
                color: "#A4AAB3",
              }}
            >
              <th
                style={{
                  padding: "8px 6px",
                  borderBottom: "1px solid #313742",
                  fontSize: "11px",
                }}
              >
                Database
              </th>

              {columns.map((scope) => (
                <th
                  key={scope}
                  style={{
                    padding: "8px 6px",
                    borderBottom: "1px solid #313742",
                    fontSize: "11px",
                    textAlign: "center",
                  }}
                >
                  {formatScopeName(scope)}
                </th>
              ))}
            </tr>
          </thead>

          <tbody>
            {scoreboard.map((entry) => (
              <tr key={entry.platform}>
                <td
                  style={{
                    padding: "10px 12px",
                    borderBottom: "1px solid #313742",
                    color: "#F9FAFB",
                    fontWeight: "bold",
                    whiteSpace: "nowrap",
                  }}
                >
                  {formatPlatformName(entry.platform)}
                </td>

                {columns.map((scope) => (
                  <StatusCell
                    key={scope}
                    result={entry.results?.[scope]}
                    notApplicable={!databaseRunsOn(entry.platform, scope)}
                  />
                ))}
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      <div
        style={{
          marginTop: "10px",
          color: "#A4AAB3",
          fontSize: "11px",
        }}
      >
        PASS/FAIL/UNKNOWN/NOT_RUN values are derived from backend assessment
        evidence. ON REQUEST: available for that scope on request.
      </div>
      <ScoreboardTimings scoreboard={scoreboard} scopes={columns} />
    </div>
  );
}

function ResourcesView({ domainScope }) {
  const { stats, loading, error, lastFetchedAt, refresh } = useResourceStats({ domainScope });

  const statusColor = (value) => {
    const num = parseFloat(value);
    if (isNaN(num)) return "#A4AAB3";
    if (num > 70) return "#EF4444";
    if (num > 30) return "#F59E0B";
    return "#10B981";
  };

  return (
    <div style={{ fontFamily: "monospace", fontSize: "11px" }}>
      <div style={{ marginBottom: "10px", display: "flex", alignItems: "center", gap: "10px" }}>
        <button
          onClick={refresh}
          style={{
            background: "transparent",
            color: "#3B82F6",
            border: "1px solid #313742",
            borderRadius: "4px",
            padding: "4px 10px",
            fontSize: "11px",
            fontFamily: "monospace",
            cursor: "pointer",
          }}
        >
          Refresh
        </button>
        <span style={{ fontSize: "11px", color: "#A4AAB3" }}>
          {loading
            ? "loading..."
            : lastFetchedAt
            ? `updated at ${lastFetchedAt.toLocaleTimeString()}`
            : "click Refresh to load stats"}
        </span>
      </div>
      {error && (
        <div style={{ color: "#EF4444", marginBottom: "8px" }}>
          [ERROR] {error}
        </div>
      )}
      {loading && stats.length === 0 && (
        <div style={{ color: "#A4AAB3" }}>Loading stats...</div>
      )}
      {stats.length === 0 && !loading && !error && (
        <div style={{ color: "#A4AAB3" }}>No active containers/pods under this scope.</div>
      )}
      {stats.length > 0 && (
        <table style={{ width: "100%", borderCollapse: "collapse" }}>
          <thead>
            <tr style={{ color: "#A4AAB3", textAlign: "left", borderBottom: "1px solid #2A2F3A" }}>
              <th style={{ padding: "6px 8px", fontWeight: 400 }}>Name</th>
              <th style={{ padding: "6px 8px", fontWeight: 400 }}>Scope</th>
              <th style={{ padding: "6px 8px", fontWeight: 400 }}>CPU %</th>
              <th style={{ padding: "6px 8px", fontWeight: 400 }}>Memory</th>
              <th style={{ padding: "6px 8px", fontWeight: 400 }}>Net I/O</th>
              <th style={{ padding: "6px 8px", fontWeight: 400 }}>Block I/O</th>
            </tr>
          </thead>
          <tbody>
            {stats.map((row, idx) => (
              <tr key={idx} style={{ borderBottom: "1px solid #22252F" }}>
                <td style={{ padding: "7px 8px", color: "#A4AAB3" }}>{row.name}</td>
                <td style={{ padding: "7px 8px", color: "#3B82F6" }}>{row.scope}</td>
                <td style={{ padding: "7px 8px", color: statusColor(row.cpu_pct) }}>{row.cpu_pct}</td>
                <td style={{ padding: "7px 8px", color: "#A4AAB3" }}>{row.mem}</td>
                <td style={{ padding: "7px 8px", color: "#A4AAB3" }}>{row.net_io}</td>
                <td style={{ padding: "7px 8px", color: "#A4AAB3" }}>{row.block_io}</td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </div>
  );
}

// runshore-ops-actions: Operations Console / Workloads / Run Diagnostics. One copy, used in two places:
// the RunShore databases header (DEMO Databases page) and, on the other pages, the row above the tabs.
export function OpsActions({ consoleOnly = false, domainScope, onOpenOperationsConsole, onRunDiagnostics, diagnosticsRunning = false, selectedDB, pipelineStatus, height = "30px" }) {
  const pipelineRunning = String(pipelineStatus || "").toUpperCase() === "RUNNING";
  return (
    <>
{ ["kubernetes", "aws", "azure", "gcp"].includes(String(domainScope || "").toLowerCase()) && (
        <button
            type="button"
            onClick={onOpenOperationsConsole}
            style={{
              flex: "0 0 auto",
              minWidth: "max-content",
              boxSizing: "border-box",
              display: "inline-flex",
              alignItems: "center",
              justifyContent: "center",
              textAlign: "center",
              whiteSpace: "nowrap",
              height,
              margin: "0",
              padding: "0 12px",
              border: "1px solid #59616B",
              borderRadius: "4px",
              background: "#2A2F3B",
              color: "#E3E7EC",
              fontFamily: "var(--font-sans)",
              fontSize: "11px",
              fontWeight: 500,
              lineHeight: 1.1,
              letterSpacing: "0.01em",
              cursor: "pointer",
            }}
          >
            Operations Console
          </button>
        )}

        { !consoleOnly && ["kubernetes", "aws", "azure", "gcp"].includes(String(domainScope || "").toLowerCase()) && ( // runshore-customer-ops-console: Workloads / Diagnostics are DEMO-only
          <button
            type="button"
            title="Workloads: processes, pods, throughput, replication and failover - live, read only"
            onClick={() => window.open( // dbplat-workloads-button
              `${PROXY_ORIGIN}/workload-monitor?scope=${encodeURIComponent(String(domainScope || "kubernetes").toLowerCase())}`,
              "runshore-workloads",
            )}
            style={{
              flex: "0 0 auto",
              minWidth: "max-content",
              boxSizing: "border-box",
              display: "inline-flex",
              alignItems: "center",
              justifyContent: "center",
              textAlign: "center",
              whiteSpace: "nowrap",
              height,
              margin: "0",
              padding: "0 12px",
              border: "1px solid #59616B",
              borderRadius: "4px",
              background: "#2A2F3B",
              color: "#E3E7EC",
              fontFamily: "var(--font-sans)",
              fontSize: "11px",
              fontWeight: 500,
              lineHeight: 1.1,
              letterSpacing: "0.01em",
              cursor: "pointer",
            }}
          >
            Workloads
          </button>
        )}


        { !consoleOnly && ["kubernetes", "aws", "azure", "gcp"].includes(String(domainScope || "").toLowerCase()) && ( // runshore-customer-ops-console: Workloads / Diagnostics are DEMO-only
          <button
            type="button"
            onClick={onRunDiagnostics}
            disabled={diagnosticsRunning || selectedDB === "NONE" || pipelineRunning}
            style={{
              flex: "0 0 auto",
              minWidth: "max-content",
              boxSizing: "border-box",
              display: "inline-flex",
              alignItems: "center",
              justifyContent: "center",
              textAlign: "center",
              whiteSpace: "nowrap",
              height,
              margin: "0",
              padding: "0 12px",
              border: "1px solid #347D63",
              borderRadius: "4px",
              background: diagnosticsRunning ? "#1F3D35" : "#17352D",
              color: "#D9F3E8",
              fontFamily: "var(--font-sans)",
              fontSize: "11px",
              fontWeight: 500,
              lineHeight: 1.1,
              letterSpacing: "0.01em",
              cursor: diagnosticsRunning || pipelineRunning ? "wait" : "pointer",
              opacity: diagnosticsRunning || selectedDB === "NONE" || pipelineRunning ? 0.65 : 1,
            }}
          >
            {diagnosticsRunning ? "Running Diagnostics…" : "Run Diagnostics"}
          </button>
        )}


    </>
  );
}

export default function DiscoveryPanel({
  styles,
  activeTab: activeTabProp,
  setActiveTab,
  refreshTrigger,
  copyFeedback,
  copyLogToClipboard,
  activeLogContext,
  setActiveLogContext,
  logHistory = [], // dbplat-activity-history
  selectedRunKey = null,
  selectActivityRun,
  domainScope,
  cloudInventoryProgress,
  containerList,
  scoreboard,
  scoreboardScopes,
  scoreboardLoading,
  scoreboardError,
  refreshScoreboard,
  resetScoreboard,
  selectedDB,
  pipelineStatus,
  onOpenOperationsConsole,
  onRunDiagnostics,
  diagnosticsRunning = false,
  hideActions = false, // runshore-ops-actions
  tabs = TABS, // runshore-customer-tabs: CUSTOMER shows a subset
}) {
  const activeTab = tabs.includes(activeTabProp) ? activeTabProp : tabs[0]; // runshore-customer-tabs
  const [askAiOpen, setAskAiOpen] = useState(activeTab === "ASK AI");
  const [askAiHasOpened, setAskAiHasOpened] = useState(activeTab === "ASK AI");
  const previousTabRef = useRef(activeTab === "ASK AI" ? "ACTIVITY" : activeTab);

  const closeAskAi = () => {
    setAskAiOpen(false);
    if (activeTab === "ASK AI") setActiveTab(previousTabRef.current || "ACTIVITY");
  };

  useEffect(() => {
    if (!askAiOpen) return undefined;
    const handleAskAiEscape = (event) => {
      if (event.key === "Escape") {
        setAskAiOpen(false);
        if (activeTab === "ASK AI") setActiveTab(previousTabRef.current || "ACTIVITY");
      }
    };
    window.addEventListener("keydown", handleAskAiEscape);
    return () => window.removeEventListener("keydown", handleAskAiEscape);
  }, [askAiOpen, activeTab, setActiveTab]);

  const tabIsActive = (tab) => activeTab === tab || (tab === "ASK AI" && askAiOpen);
  const [feedCollapsed, setFeedCollapsed] = useCollapsed("runshore.collapse.activity"); // runshore-collapse-panels
  // runshore-log-follow-v2: each new run starts at the bottom; manual scroll-up is respected within that run.
  const feedRef = useRef(null);
  // runId identifies a selected history entry; startedAt distinguishes repeated runs
  // of the same operation while remaining stable during streamed log updates.
  const feedRunKey = activeLogContext
    ? `${runId(activeLogContext)}|${String(activeLogContext.startedAt ?? "")}`
    : "";
  const previousFeedRunKeyRef = useRef(feedRunKey);
  useEffect(() => {
    const el = feedRef.current;
    const isNewRun = previousFeedRunKeyRef.current !== feedRunKey;
    if (isNewRun) {
      previousFeedRunKeyRef.current = feedRunKey;
      if (el) el.dataset.runshoreStick = "1";
    }
    if (!el || activeTab !== "ACTIVITY") return undefined;
    if (el.dataset.runshoreStick === "0") return undefined;

    const scrollToLatest = () => {
      if (feedRef.current === el && el.dataset.runshoreStick !== "0") {
        el.scrollTop = el.scrollHeight;
      }
    };
    // Apply after React commits and browser layout; recheck the stick flag so
    // a reader can still scroll upward without being pulled back down.
    scrollToLatest();
    const frame = window.requestAnimationFrame(scrollToLatest);
    return () => window.cancelAnimationFrame(frame);
  }, [feedRunKey, activeLogContext?.logStream, activeTab, feedCollapsed]);
  // Match the existing database panel pipeline guard.
  const pipelineRunning = String(pipelineStatus || "").toUpperCase() === "RUNNING";
  const handleClearLog = () => {
    setActiveLogContext(null);
  };

  const renderContent = () => {
    if (refreshTrigger) {
      return null;
    }

    switch (activeTab) {
      case "CONTAINERS":
        return (
          <ContainersTab
            styles={styles}
            domainScope={domainScope}
            containerList={containerList}
            setActiveLogContext={setActiveLogContext}
            setActiveTab={setActiveTab}
          />
        );

      case "ACTIVITY":
        return (
          <ActivityView
            activeLogContext={activeLogContext}
          />
        );

      case "SCOREBOARD":
        return (
          <ScoreboardView
            scoreboard={scoreboard}
            scoreboardScopes={scoreboardScopes}
            scoreboardLoading={scoreboardLoading}
            scoreboardError={scoreboardError}
            refreshScoreboard={refreshScoreboard}
          />
        );

      case "RESOURCES":
        return <ResourcesView domainScope={domainScope} />;
      case "ASK AI":
        // The assistant is rendered in the floating dialog, not in the feed.
        return <ActivityView activeLogContext={activeLogContext} />;
      case "LEARN":
        return <LearnTab />;

      default:
        return null;
    }
  };

  return (
    <section style={{ ...styles.centerTrack, position: "relative", display: "flex", flexDirection: "column", gap: "16px", minHeight: styles.centerTrack?.minHeight ?? 0 /* runshore-customer-scroll-all-v2 */ }}>
      {/* runshore-feed-panel: the tabs are one panel, the feed another -- so each lines up with the panel beside it
          (Choose observability | tabs, Platform status | feed) */}
      <div style={{ ...styles.panel, flex: "0 0 auto", height: "44px", boxSizing: "border-box", overflow: "hidden" }}>
        {/* runshore-action-toolbar: Operations Console / Workloads / Run Diagnostics -- a row above the tabs,
            unless the page shows them in the RunShore databases header (hideActions) */}
        {!hideActions && (
          <div className="runshore-action-group" style={{ display: "flex", justifyContent: "flex-end", alignItems: "center", gap: "6px", padding: "8px 10px", borderBottom: "1px solid #39404B", whiteSpace: "nowrap", flexWrap: "wrap" }}>
            <OpsActions domainScope={domainScope} onOpenOperationsConsole={onOpenOperationsConsole} onRunDiagnostics={onRunDiagnostics}
              diagnosticsRunning={diagnosticsRunning} selectedDB={selectedDB} pipelineStatus={pipelineStatus} />
          </div>
        )}

        <nav style={{ ...styles.tabNav, justifyContent: "flex-start", flexWrap: "wrap", alignItems: "stretch", overflowX: "hidden", minWidth: 0, width: "100%", boxSizing: "border-box", gap: "4px", height: "auto", minHeight: "42px" }} /* runshore-tabwrap-v1: wraps when the centre column is narrow, so no button is cut off */>
          <div className="runshore-discovery-tabs" style={{ display: "flex", flex: "0 0 auto", alignItems: "center", gap: "4px", whiteSpace: "nowrap" }}>

          {tabs.map((tab) => (
          <button
            key={tab}
            type="button"
            style={{ ...(tabIsActive(tab) ? styles.tabNavBtnActive : styles.tabNavBtn), flex: "0 0 auto", minWidth: "max-content", boxSizing: "border-box", display: "inline-flex", alignItems: "center", justifyContent: "center", textAlign: "center", whiteSpace: "nowrap", minHeight: "42px", padding: "7px 10px", fontFamily: "var(--font-sans)", fontSize: "17px", fontWeight: tabIsActive(tab) ? 700 : 600, lineHeight: 1.1, letterSpacing: "0.01em", textTransform: "none" }}
            onClick={() => {
              if (tab === "ASK AI") {
                previousTabRef.current = activeTab === "ASK AI" ? "ACTIVITY" : activeTab;
                setAskAiHasOpened(true);
                setAskAiOpen(true);
              } else {
                setActiveTab(tab);
                if (feedCollapsed) setFeedCollapsed(false);
              }
            }}
          >
              {tab === "ASK AI" ? "Ask AI" : tab.charAt(0) + tab.slice(1).toLowerCase()}
            </button>
          ))}

          </div>
        </nav>
      </div>

      <div style={{ ...styles.panel, flex: "1 1 auto", minHeight: 0 }}>
        <div style={styles.panelHeader}>
          <h2 style={styles.panelTitle}>
            {activeTab === "ASK AI" ? "Ask AI" : activeTab.charAt(0) + activeTab.slice(1).toLowerCase()} Discovery Feed
          </h2>

          <div style={{ display: "flex", gap: "6px" }}>
            {/* dbplat-activity-history: pick any earlier run on this scope */}
            {activeTab === "ACTIVITY" && logHistory.length > 0 && selectActivityRun && (
              <select
                aria-label="Show an earlier run"
                title="Runs on this scope, newest first. Full logs: runtime/executions/"
                style={{ ...styles.btnRefresh, maxWidth: "340px" }}
                value={selectedRunKey || runId(activeLogContext) || ""}
                onChange={(event) => selectActivityRun(event.target.value || null)}
              >
                {!runId(activeLogContext) && <option value="">Current</option>}
                {logHistory.map((entry) => (
                  <option key={runId(entry)} value={runId(entry)}>
                    {runLabel(entry)}
                  </option>
                ))}
              </select>
            )}
            {activeTab === "ACTIVITY" && (
              <button
                type="button"
                style={{ ...styles.btnRefresh, ...(activeLogContext ? {} : { opacity: 0.5, cursor: "default" }) }}
                onClick={handleClearLog}
                disabled={!activeLogContext}
              >
                Clear
              </button>
            )}
            <button
              type="button"
              style={styles.btnRefresh}
              onClick={copyLogToClipboard}
            >
              {copyFeedback ? "Copied" : "Copy Log"}
            </button>
            <CollapseButton collapsed={feedCollapsed} onToggle={() => setFeedCollapsed(!feedCollapsed)} label="the activity feed" />
          </div>
        </div>

        {!feedCollapsed && (<div style={styles.panelBody}>
          <div style={styles.terminalBody}>
            {/* LEARN lifts the height limit. Use overflowY (the same longhand as
                styles.terminalStream), never the "overflow" shorthand: when React
                swaps a shorthand for a longhand it clears both, and Activity then
                lost its scrolling after a visit to LEARN. */}
            <div ref={feedRef} onScroll={(e) => { const t = e.currentTarget; t.dataset.runshoreStick = (t.scrollHeight - t.scrollTop - t.clientHeight < 48) ? "1" : "0"; }} style={activeTab === "LEARN" || activeTab === "APPS" /* dbplat-client-apps-copy */ ? { ...styles.terminalStream, maxHeight: "none", overflowY: "visible", paddingBottom: 0, flex: 1, display: "flex", flexDirection: "column" } : activeTab === "ASK AI" /* runshore-ask-ai-fit-v1: the chat scrolls inside; the text box stays visible */ ? { ...styles.terminalStream, display: "flex", flexDirection: "column", overflowY: "hidden", paddingBottom: 0, flex: "1 1 0", minHeight: 0, boxSizing: "border-box", width: "100%" } : { ...styles.terminalStream, paddingBottom: "28px" }}>
              {activeTab === "ACTIVITY" &&
                cloudInventoryProgress?.provider === domainScope && (
                  <CloudInventoryProgressView
                    progress={cloudInventoryProgress}
                  />
                )}
              {renderContent()}
            </div>

          </div>
        </div>)}
      </div>
      {askAiHasOpened && createPortal(
        <div
          role="presentation"
          aria-hidden={!askAiOpen}
          onMouseDown={(event) => {
            if (event.target === event.currentTarget) closeAskAi();
          }}
          style={{
            position: "fixed",
            inset: 0,
            zIndex: 12500,
            display: askAiOpen ? "flex" : "none",
            alignItems: "center",
            justifyContent: "center",
            padding: "20px",
            boxSizing: "border-box",
            background: "rgba(12, 16, 22, 0.48)",
            backdropFilter: "blur(3px)",
          }}
        >
          <section
            role="dialog"
            aria-modal="true"
            aria-labelledby="runshore-ask-ai-dialog-title"
            style={{
              display: "flex",
              flexDirection: "column",
              width: "min(920px, calc(100vw - 40px))",
              height: "min(760px, calc(100dvh - 40px))",
              maxHeight: "calc(100vh - 40px)",
              minHeight: 0,
              minWidth: 0,
              overflow: "hidden",
              background: "#202832",
              color: "#E3E7EC",
              border: "1px solid #4A5663",
              borderRadius: "15px",
              boxShadow: "0 24px 80px rgba(0, 0, 0, 0.48)",
            }}
          >
            <header
              style={{
                display: "flex",
                alignItems: "center",
                justifyContent: "space-between",
                gap: "14px",
                padding: "15px 19px",
                background: "#252F3A",
                borderBottom: "1px solid #3B4652",
                flexShrink: 0,
                fontFamily: 'var(--font-sans, system-ui, -apple-system, "Segoe UI", sans-serif)',
              }}
            >
              <div style={{ display: "flex", alignItems: "center", gap: "12px", minWidth: 0 }}>
                <div
                  aria-hidden="true"
                  style={{
                    width: "34px",
                    height: "34px",
                    borderRadius: "10px",
                    display: "grid",
                    placeItems: "center",
                    flexShrink: 0,
                    background: "#344657",
                    color: "#DCE7F1",
                    fontSize: "17px",
                    fontWeight: 700,
                  }}
                >
                  ✦
                </div>
                <div style={{ minWidth: 0 }}>
                  <h2
                    id="runshore-ask-ai-dialog-title"
                    style={{ margin: 0, color: "#F0F3F6", fontSize: "16px", fontWeight: 650, letterSpacing: "-0.01em" }}
                  >
                    Ask AI
                  </h2>
                  <div style={{ marginTop: "3px", color: "#AAB5C0", fontSize: "12px" }}>
                    RunShore assistant · {domainScope} scope · Read-only
                  </div>
                </div>
              </div>
              <button
                type="button"
                onClick={closeAskAi}
                aria-label="Close Ask AI"
                title="Close Ask AI (Esc)"
                style={{
                  width: "34px",
                  height: "34px",
                  display: "grid",
                  placeItems: "center",
                  border: "1px solid #4A5663",
                  borderRadius: "9px",
                  background: "#303B47",
                  color: "#E3E7EC",
                  fontSize: "20px",
                  lineHeight: 1,
                  cursor: "pointer",
                  flexShrink: 0,
                }}
              >
                ×
              </button>
            </header>
            <div
              style={{
                flex: "1 1 0",
                minHeight: 0,
                minWidth: 0,
                display: "flex",
                flexDirection: "column",
                padding: "17px 20px 15px",
                boxSizing: "border-box",
              }}
            >
              <AskAiTab domainScope={domainScope} selectedDB={selectedDB} isOpen={askAiOpen} />
            </div>
          </section>
        </div>,
        document.body
      )}
    </section>
  );
}
