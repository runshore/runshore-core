#!/usr/bin/env bash
# =============================================================================
# runshore-v2-tabwrap-v1.sh
# RUN ON: Mac (any Terminal). Frontend-only change to ~/runshore-v2.
#
# What it does (frontend only, one line)
#   The Activity / Containers / ... tab bar wraps onto a second line when the
#   centre column is narrow, instead of cutting off Operations Console /
#   Workloads / Run Diagnostics. On a wide screen it stays one line.
#
# Safety
#   - Each file must be exactly the version these edits were made from
#     (SHA-256). If you changed one since, it stops and writes nothing.
#   - Backup, Vite build, automatic restore if the build fails. Idempotent.
#   - No backend change, no restarts, no git, Docker untouched.
#   - Output logged and copied to the clipboard.
# =============================================================================
set -Eeuo pipefail
REPO="${RUNSHORE_REPO:-$HOME/runshore-v2}"
FE="$REPO/ui/frontend"; SRC="$FE/src"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP="$REPO/logs/backups/tabwrap-$TS"
LOGDIR="$REPO/logs/ui-changes"; LOG="$LOGDIR/tabwrap-$TS.log"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs-tabwrap.XXXXXX")"
APPLIED=0
mkdir -p "$LOGDIR"
exec > >(tee "$LOG") 2>&1

# path | expected sha256 before | sha256 after (new)  ("-" = file is new)
FILES=(
  "components/DiscoveryPanel.jsx|afbb8306bba792b535e03940ec80d6022604981b786fa71cc632ada331ec7c31|070a15646292cd1365e4051acfa664115fa1a83378b045568d39e3579732311d"
)

run()  { echo "+ $*"; "$@"; }
step() { echo; echo "=== $* ==="; }
sha()  { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -c1-64; else sha256sum "$1" | cut -c1-64; fi; }

restore_backup() {
  for e in "${FILES[@]}"; do
    IFS='|' read -r p b a <<<"$e"
    if [ "$b" = "-" ]; then run rm -f "$SRC/$p"
    elif [ -f "$BACKUP/src/$p" ]; then run cp -p "$BACKUP/src/$p" "$SRC/$p"; fi
  done
  rmdir "$SRC/components/shared" 2>/dev/null || true
  echo "Backup restored. Files are as they were before this script."
}
finish() {
  local rc=$?
  if [ "$APPLIED" = "1" ] && [ "$rc" != "0" ]; then echo; echo "=== FAILED (exit $rc): restoring backup ==="; restore_backup || true; fi
  rm -rf "$WORK"
  echo; echo "Log: $LOG"
  if command -v pbcopy >/dev/null 2>&1; then sleep 0.3; pbcopy < "$LOG" && echo "(Output copied to clipboard.)"; fi
}
trap finish EXIT

write_embedded() {
  mkdir -p "$WORK/new"
  cat > "$WORK/new/DiscoveryPanel.jsx" <<'RS_EOF_FILE'
import React, { useEffect, useState } from "react";
import { runTimerLine } from "../hooks/runTimer"; // dbplat-run-timer
import { runId, runLabel } from "../hooks/activityHistory"; // dbplat-activity-history
import ContainersTab from "./ContainersTab";
import AskAiTab from "./AskAiTab";
import LearnTab from "./LearnTab"; // dbplat-learn
import ClientAppsTab from "./ClientAppsTab"; // dbplat-client-apps
import DiagnosticsView from "./DiagnosticsView"; // dbplat-diagnostics-find
import InsightsView from "./InsightsView"; // dbplat-insights-charts
import ScoreboardTimings from "./ScoreboardTimings"; // dbplat-scoreboard-timings
import useResourceStats from "../hooks/useResourceStats";
import { databaseRunsOn, LOCAL_ONLY_NOTE, ON_REQUEST_LABEL } from "../hooks/scopeSupport"; // dbplat-sybase-local-only

const TABS = [
  "ACTIVITY",
  "CONTAINERS",
  "SCOREBOARD",
  "RESOURCES",
  "ASK AI",
  "LEARN",
  "APPS", // dbplat-client-apps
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
        fontSize: "12px",
        fontWeight: 600,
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
        fontSize: "12px",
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
        fontSize: "11px",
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
        <strong style={{ color: "#E5E7EB", fontSize: "12px" }}>
          {String(progress.provider).toUpperCase()} resource inventory
        </strong>

        <span
          style={{
            color: statusColor,
            fontSize: "10px",
            fontWeight: 600,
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
            fontSize: "12px",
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
          fontSize: "12px",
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
            fontSize: "12px",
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
        fontSize: "12px",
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
              fontSize: "12px",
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
            fontSize: "12px",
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
            fontSize: "12px",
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
                  fontSize: "12px",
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
                    fontSize: "12px",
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
          fontSize: "12px",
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
    <div style={{ fontFamily: "monospace", fontSize: "12px" }}>
      <div style={{ marginBottom: "10px", display: "flex", alignItems: "center", gap: "10px" }}>
        <button
          onClick={refresh}
          style={{
            background: "transparent",
            color: "#3B82F6",
            border: "1px solid #313742",
            borderRadius: "4px",
            padding: "4px 10px",
            fontSize: "12px",
            fontFamily: "monospace",
            cursor: "pointer",
          }}
        >
          Refresh
        </button>
        <span style={{ fontSize: "12px", color: "#A4AAB3" }}>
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

export default function DiscoveryPanel({
  styles,
  activeTab,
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
}) {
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
        return <AskAiTab domainScope={domainScope} />;
      case "LEARN":
        return <LearnTab />;
      case "APPS":
        return <ClientAppsTab containerList={containerList} domainScope={domainScope} />;

      default:
        return null;
    }
  };

  return (
    <section style={{ ...styles.centerTrack, position: "relative" }}>
      <div style={{ ...styles.panel, flex: "1 1 auto" }}>
        <nav style={{ ...styles.tabNav, justifyContent: "flex-start", flexWrap: "wrap", alignItems: "stretch", overflowX: "hidden", minWidth: 0, width: "100%", boxSizing: "border-box", gap: "4px", height: "auto", minHeight: "42px" }} /* runshore-tabwrap-v1: wraps when the centre column is narrow, so no button is cut off */>
          <div className="runshore-discovery-tabs" style={{ display: "flex", flex: "0 0 auto", alignItems: "center", gap: "4px", whiteSpace: "nowrap" }}>

          {TABS.map((tab) => (
          <button
            key={tab}
            type="button"
            style={{ ...(activeTab === tab ? styles.tabNavBtnActive : styles.tabNavBtn), flex: "0 0 auto", minWidth: "max-content", boxSizing: "border-box", display: "inline-flex", alignItems: "center", justifyContent: "center", textAlign: "center", whiteSpace: "nowrap", minHeight: "42px", padding: "7px 10px", fontFamily: "var(--font-sans)", fontSize: "18px", fontWeight: activeTab === tab ? 700 : 600, lineHeight: 1.1, letterSpacing: "0.01em", textTransform: "none" }}
            onClick={() => setActiveTab(tab)}
          >
              {tab === "ASK AI" ? "Ask AI" : tab.charAt(0) + tab.slice(1).toLowerCase()}
            </button>
          ))}

          </div>
          <div className="runshore-action-group" style={{ display: "flex", flex: "0 0 auto", alignItems: "center", gap: "6px", marginLeft: "auto", paddingLeft: "10px", borderLeft: "1px solid #39404B", whiteSpace: "nowrap" }}>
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
              minHeight: "42px",
              margin: "0",
              padding: "7px 9px",
              border: "1px solid #59616B",
              borderRadius: "4px",
              background: "#2A2F3B",
              color: "#E3E7EC",
              fontFamily: "var(--font-sans)",
              fontSize: "18px",
              fontWeight: 600,
              lineHeight: 1.1,
              letterSpacing: "0.01em",
              cursor: "pointer",
            }}
          >
            Operations Console
          </button>
        )}

        { ["kubernetes", "aws", "azure", "gcp"].includes(String(domainScope || "").toLowerCase()) && (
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
              minHeight: "42px",
              margin: "0",
              padding: "7px 9px",
              border: "1px solid #59616B",
              borderRadius: "4px",
              background: "#2A2F3B",
              color: "#E3E7EC",
              fontFamily: "var(--font-sans)",
              fontSize: "18px",
              fontWeight: 600,
              lineHeight: 1.1,
              letterSpacing: "0.01em",
              cursor: "pointer",
            }}
          >
            Workloads
          </button>
        )}


        { ["kubernetes", "aws", "azure", "gcp"].includes(String(domainScope || "").toLowerCase()) && (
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
              minHeight: "42px",
              margin: "0",
              padding: "7px 9px",
              border: "1px solid #347D63",
              borderRadius: "4px",
              background: diagnosticsRunning ? "#1F3D35" : "#17352D",
              color: "#D9F3E8",
              fontFamily: "var(--font-sans)",
              fontSize: "18px",
              fontWeight: 700,
              lineHeight: 1.1,
              letterSpacing: "0.01em",
              cursor: diagnosticsRunning || pipelineRunning ? "wait" : "pointer",
              opacity: diagnosticsRunning || selectedDB === "NONE" || pipelineRunning ? 0.65 : 1,
            }}
          >
            {diagnosticsRunning ? "Running Diagnostics…" : "Run Diagnostics"}
          </button>
        )}


          </div>
        </nav>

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
          </div>
        </div>

        <div style={styles.panelBody}>
          <div style={styles.terminalBody}>
            {/* LEARN lifts the height limit. Use overflowY (the same longhand as
                styles.terminalStream), never the "overflow" shorthand: when React
                swaps a shorthand for a longhand it clears both, and Activity then
                lost its scrolling after a visit to LEARN. */}
            <div style={activeTab === "LEARN" || activeTab === "APPS" /* dbplat-client-apps-copy */ ? { ...styles.terminalStream, maxHeight: "none", overflowY: "visible", paddingBottom: 0, flex: 1, display: "flex", flexDirection: "column" } : styles.terminalStream}>
              {activeTab === "ACTIVITY" &&
                cloudInventoryProgress?.provider === domainScope && (
                  <CloudInventoryProgressView
                    progress={cloudInventoryProgress}
                  />
                )}
              {renderContent()}
            </div>

          </div>
        </div>
      </div>
    </section>
  );
}
RS_EOF_FILE
}

step "1. Preflight (read only)"
echo "Repo: $REPO"
[ -d "$SRC" ] || { echo "STOP: $SRC not found."; exit 1; }
run git -C "$REPO" branch --show-current || true
run git -C "$REPO" log -1 --oneline || true
grep -q "runshore-registration-v1" "$SRC/components/shared/ObsRegistration.jsx" 2>/dev/null || { echo "STOP: step 2 (Registration panel) is not applied. Run step 2 first."; exit 1; }
run node -v
write_embedded

step "2. Check each file is the expected version (nothing is written)"
todo=0; done_=0; bad=0
for e in "${FILES[@]}"; do
  IFS='|' read -r p b a <<<"$e"
  f="$SRC/$p"
  if [ -f "$f" ]; then cur="$(sha "$f")"; else cur="-"; fi
  if [ "$cur" = "$a" ]; then echo "  [already applied] $p"; done_=$((done_+1))
  elif [ "$b" != "-" ] && case ",$b," in *",$cur,"*) true;; *) false;; esac; then echo "  [ok, will replace] $p"; todo=$((todo+1))
  elif [ "$b" = "-" ] && [ "$cur" = "-" ]; then echo "  [new file] $p"; todo=$((todo+1))
  else echo "  [CHANGED SINCE REVIEW] $p  (found ${cur:0:12})"; bad=$((bad+1)); fi
done
if [ "$bad" -gt 0 ]; then echo "STOP: $bad file(s) differ from the reviewed version. Nothing was written. Send me this output."; exit 1; fi
if [ "$todo" -eq 0 ]; then echo "Already applied. Re-running the build only."; ( cd "$FE" && run npm run build ); echo; echo "RESULT: already applied, build OK."; exit 0; fi

echo
read -r -p "Apply the tab-bar wrap fix? (Type y and Enter. Do not paste other commands while this waits.) " ans
[ "$ans" = "y" ] || { echo "Cancelled. Nothing changed."; exit 0; }

step "3. Backup"
run mkdir -p "$BACKUP/src"
for e in "${FILES[@]}"; do
  IFS='|' read -r p b a <<<"$e"
  [ "$b" = "-" ] && continue
  run mkdir -p "$BACKUP/src/$(dirname "$p")"
  run cp -p "$SRC/$p" "$BACKUP/src/$p"
done
{ echo "Created: $(date '+%Y-%m-%d %H:%M:%S %z')"; echo "Script: runshore-v2-tabwrap-v1.sh"
  echo "HEAD: $(git -C "$REPO" rev-parse HEAD 2>/dev/null || echo n/a)"; echo; git -C "$REPO" status --short 2>/dev/null || true; } > "$BACKUP/MANIFEST.txt"
echo "Backup: $BACKUP"

step "4. Apply (complete replacement files)"
APPLIED=1
for e in "${FILES[@]}"; do
  IFS='|' read -r p b a <<<"$e"
  run mkdir -p "$SRC/$(dirname "$p")"
  run cp "$WORK/new/$(basename "$p")" "$SRC/$p"
  [ "$(sha "$SRC/$p")" = "$a" ] || { echo "STOP: $p did not write correctly."; exit 1; }
done

step "5. Validate"
( cd "$REPO" && run git diff --check -- ui/frontend/src ) || { echo "Whitespace check failed."; exit 1; }
( cd "$FE" && run npm run build )
APPLIED=0

step "6. Done"
echo "Check in Chrome (Vite reloads by itself, no restart needed):"
echo "  http://127.0.0.1:5173/?mode=demo&view=connect   tab bar wraps; Run Diagnostics fully visible"
echo
echo "Rollback:"
echo "  cp -Rp \"$BACKUP/src/\" \"$SRC/\""
echo
echo "RESULT: tab-bar fix applied, build OK. Nothing committed."
