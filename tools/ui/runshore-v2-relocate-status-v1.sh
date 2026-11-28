#!/usr/bin/env bash
# =============================================================================
# runshore-v2-relocate-status-v1.sh
# RUN ON: Mac (any Terminal). Frontend-only change to ~/runshore-v2.
#
# What it does (frontend only)
#   DEMO > Databases becomes three columns:
#     Deploy/Destroy | RunShore Databases table + Activity panel | Platform Status
#   The table and the Activity panel share the centre column (they line up), so the
#   Activity panel rises to sit under the table; Platform Status has the right column.
#   Other DEMO pages keep their layout. Replaces tidy-databases-v1 (not run).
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
BACKUP="$REPO/logs/backups/relocate-status-$TS"
LOGDIR="$REPO/logs/ui-changes"; LOG="$LOGDIR/relocate-status-$TS.log"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs-reloc.XXXXXX")"
APPLIED=0
mkdir -p "$LOGDIR"
exec > >(tee "$LOG") 2>&1

# path | expected sha256 before | sha256 after (new)  ("-" = file is new)
FILES=(
  "App.jsx|18e76847dcfbb16268d962b2eb2699fa18896bd18119359a174773c19771bded|455614a2a2a3f34af04b43ba38e4b6be7836fd5d465e914d51e8fa775f704463"
  "components/observe/ObserveWorkspace.jsx|d5e75252c2142d08eebc8a77756413c7f495ee05e16ee8a1e3a5097ba587517d|b2cdcdf4843e54691c1666179c3fdf6abe7027c3bc881658254f7f80c9936fa7"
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
  cat > "$WORK/new/App.jsx" <<'RS_EOF_FILE'
import React, { useState, useEffect, useRef, useCallback } from 'react';
import usePipeline from './hooks/usePipeline';
import { getDatabaseWorkloadStatus } from './context/platformReducer';
import useConnectionInfo from './hooks/useConnectionInfo';
import PipelineModal from './components/PipelineModal';
import PlatformStatusPanel from './components/PlatformStatusPanel';
import DiscoveryPanel from './components/DiscoveryPanel';
import OperationsConsoleModal from "./components/OperationsConsoleModal";
import DatabaseOperationsPanel from './components/DatabaseOperationsPanel';
import ObservabilityOperationsPanel from './components/ObservabilityOperationsPanel';
 import ConnectionInfoPanel from "./components/ConnectionInfoPanel";
import AdminCredentialsPanel from "./components/AdminCredentialsPanel";
import ObserveWorkspace from "./components/observe/ObserveWorkspace"; // dbplat-observe-mode
import DemoExperience from "./components/observe/DemoExperience";
import InhouseImportPanel from "./components/inhouse/InhouseImportPanel"; // runshore-workspace-remap-v1
import CustomerDatabasesPanel from "./components/observe/CustomerDatabasesPanel"; // dbplat-observe-mode
import { DEMO_ONLY_VIEWS, readAppMode, readObserveView, writeUrl } from "./components/observe/observeMode"; // dbplat-observe-mode
import usePlatform from './hooks/usePlatform';
import useContainerInventory from "./hooks/useContainerInventory";
import useWorkloadStatus from "./hooks/useWorkloadStatus";
import useScopeManagement from "./hooks/useScopeManagement";
import useActionGuards from "./hooks/useActionGuards";
import useTeardown from "./hooks/useTeardown";
import useClipboard from "./hooks/useClipboard";
import useScoreboard from "./hooks/useScoreboard";
 import useContainersTab from "./hooks/useContainersTab";
import { getScopeOptions, getScope, runDatabaseDiagnostics, getHostInfo } from "./services/platformApi";
import { BACKEND_ORIGIN, PROXY_ORIGIN } from "./services/hosts"; // dbplat-same-host-api


const styles = {
  consoleApp: { backgroundColor: '#181C24', color: '#EBEEF1', fontFamily: 'var(--font-sans)', fontSize: '12px', fontWeight: 400, lineHeight: 1.45, minHeight: '100vh', padding: '20px', boxSizing: 'border-box', textAlign: 'left', position: 'relative' },
  masterFlexContainer: { display: 'flex', gap: '24px', alignItems: 'stretch', width: '100%' }, // FIX: was 'stretch', forcing DiscoveryPanel to match the taller sidebar's height regardless of its own content
  // WIDENED (this session): was 25%/50%/25% -- confirmed live via real
  // feedback that the center panel (Containers/Scoreboard/Activity/
  // Evidence/Reports) felt cramped, especially the Scoreboard now that
  // it genuinely covers 6 real scope columns (docker/kubernetes/vm/
  // aws/azure/gcp, expanded this session) instead of the original 2.
  // Moved 5% from each side panel to the center rather than an
  // extreme rebalance -- side panels (Platform Status, Database/
  // Observability Operations) still need enough width for their own
  // labels/dropdowns to stay readable.
  leftTrack: { width: '20%', display: 'flex', flexDirection: 'column' },
  centerTrack: { width: '60%', minWidth: 0, display: 'flex', flexDirection: 'column' },
  rightTrack: { width: '20%', display: 'flex', flexDirection: 'column', gap: '16px', alignSelf: 'stretch' },
  titleText: { fontSize: '14px', margin: '0 0 4px 0', fontWeight: 700, color: '#EBEEF1', textAlign: 'center', textTransform: 'none', letterSpacing: '0.01em' },
  subtitleText: { fontSize: '12px', margin: '0 0 10px 0', color: '#A1A7AF', textAlign: 'center', fontWeight: 400 },
  ribbon: { display: 'flex', flexWrap: 'wrap', gap: '8px', backgroundColor: '#22252F', border: '1px solid #313742', padding: '7px 12px', borderRadius: '6px', marginBottom: '10px', justifyContent: 'center' },
  badge: { fontSize: '12px', fontFamily: 'var(--font-sans)', fontWeight: 400, backgroundColor: '#262B34', padding: '4px 9px', borderRadius: '4px', border: '1px solid #39404B', color: '#B3B8BE' },
  scopeBar: { display: 'flex', gap: '18px', alignItems: 'center', fontSize: '12px', fontFamily: 'var(--font-sans)', fontWeight: 400, color: '#AFB4BC', marginBottom: '10px', justifyContent: 'center' },
  radioLabel: { display: 'flex', alignItems: 'center', gap: '6px', cursor: 'pointer', color: '#F9FAFB' },
  panel: { backgroundColor: '#22252F', border: '1px solid #313742', borderRadius: '6px', overflow: 'hidden', display: 'flex', flexDirection: 'column', height: 'auto' },
  panelHeader: { backgroundColor: '#293342', borderTop: '1px solid #46515F', borderBottom: '1px solid #39404B', padding: '8px 12px', height: '42px', minHeight: '42px', boxSizing: 'border-box', display: 'flex', justifyContent: 'space-between', alignItems: 'center' },
  panelTitle: { fontSize: '14px', fontFamily: 'var(--font-sans)', textTransform: 'uppercase', letterSpacing: '0.055em', color: '#F3F6FA', margin: 0, fontWeight: 700 },
  panelBody: { padding: '12px', flexGrow: 1, display: 'flex', flexDirection: 'column' },
  listStack: { display: 'flex', flexDirection: 'column', gap: '10px' },
  listRow: { display: 'flex', justifyContent: 'space-between', gap: '8px', fontSize: '12px', fontWeight: 400, borderBottom: '1px solid #333A43', paddingBottom: '5px' },
  listValue: { fontSize: '12px', fontWeight: 500 },
  formGroup: { marginBottom: '10px' },
  formLabel: { display: 'block', fontSize: '12px', color: '#A8AEB6', margin: '0 0 5px 0', fontWeight: 500, textAlign: 'left' },
  formSelect: { width: '100%', boxSizing: 'border-box', backgroundColor: '#1C1F27', color: '#EBEEF1', border: '1px solid #3C434E', borderRadius: '4px', padding: '6px 9px', fontSize: '12px', fontWeight: 400, fontFamily: 'var(--font-sans)', outline: 'none', cursor: 'pointer' },
  btnDisabled: { opacity: 0.45, cursor: 'not-allowed', backgroundColor: '#484E56', color: '#A4AAB3' },
  btnPrimary: { width: '100%', boxSizing: 'border-box', fontFamily: 'var(--font-sans)', fontSize: '12px', fontWeight: 500, textTransform: 'none', padding: '8px 10px', borderRadius: '4px', border: '1px solid #48515D', cursor: 'pointer', backgroundColor: '#2D353F', color: '#E3E7EC', marginTop: 'auto' },
  btnDanger: { background: 'none', border: '1px solid #A85C62', color: '#D58E93', padding: '6px 12px', borderRadius: '4px', fontSize: '12px', fontWeight: 500, cursor: 'pointer', width: '100%' },
  btnRefresh: { background: '#272C36', border: '1px solid #484F5A', color: '#B5BAC2', padding: '4px 9px', borderRadius: '4px', fontSize: '12px', fontWeight: 500, fontFamily: 'var(--font-sans)', cursor: 'pointer' },
  tabNav: { display: 'flex', gap: '4px', marginBottom: '-1px', zIndex: 10, position: 'relative', justifyContent: 'center' },
  tabNavBtn: { backgroundColor: '#22252F', border: '1px solid #39404B', borderBottom: 'none', color: '#A9AFB7', padding: '7px 13px', fontSize: '12px', fontWeight: 400, borderRadius: '4px 4px 0 0', cursor: 'pointer', textTransform: 'uppercase' },
  tabNavBtnActive: { backgroundColor: '#2A2F3A', border: '1px solid #39404B', borderBottom: '2px solid #4B8DCC', color: '#EBEEF1', padding: '7px 13px', fontSize: '12px', fontWeight: 500, borderRadius: '4px 4px 0 0', cursor: 'pointer', textTransform: 'uppercase' },
  terminalBody: { backgroundColor: '#1C1F27', padding: '14px', fontFamily: '"SF Mono", "JetBrains Mono", "Fira Code", "Cascadia Code", Consolas, Menlo, monospace', fontSize: '12px', fontWeight: 400, flexGrow: 1, display: 'flex', flexDirection: 'column', justifyContent: 'space-between', minHeight: '380px', borderRadius: '4px', border: '1px solid #39404B' },
  terminalStream: { color: 'var(--color-text-primary, #F3F3F3)', paddingBottom: '12px', lineHeight: '1.6', textAlign: 'left', maxHeight: '340px', overflowY: 'auto' },
  containerLogBlock: { borderBottom: '1px solid #313742', paddingBottom: '8px', marginBottom: '8px', color: '#3B82F6', whiteSpace: 'nowrap' },
  modalOverlay: { position: 'fixed', top: 0, left: 0, right: 0, bottom: 0, backgroundColor: 'rgba(19, 22, 31, 0.85)', backdropFilter: 'blur(6px)', display: 'flex', justifyContent: 'center', alignItems: 'center', zIndex: 999 },
  modalWindow: { backgroundColor: '#22252F', border: '1px solid #3B82F6', borderRadius: '8px', width: '420px', overflow: 'hidden', boxShadow: '0 20px 25px -5px rgba(0, 0, 0, 0.5)' },
  modalBtnConfirm: { background: '#315F91', color: '#EAF2FA', border: '1px solid #698198', padding: '8px 16px', borderRadius: '4px', fontFamily: 'var(--font-sans)', fontWeight: 500, cursor: 'pointer', textTransform: 'none', fontSize: '12px' },
  modalBtnAbort: { background: '#292F39', color: '#B6BBC2', border: '1px solid #4D5661', padding: '8px 16px', borderRadius: '4px', fontFamily: 'var(--font-sans)', cursor: 'pointer', textTransform: 'none', fontSize: '12px', fontWeight: 400 },
  evidenceRow: { borderBottom: '1px solid #313742', paddingBottom: '8px', marginBottom: '10px', display: 'flex', justifyContent: 'space-between', alignItems: 'center' },
  evidenceLabel: { color: '#EBEEF1', fontSize: '12px', fontWeight: 500 },
  evidenceSub: { color: '#A8AEB6', fontSize: '12px', display: 'block', marginTop: '2px', fontWeight: 400 },
  evidenceDownloadBtn: { backgroundColor: '#313742', border: '1px solid #313742', color: '#3B82F6', padding: '4px 8px', borderRadius: '4px', cursor: 'pointer', fontSize: '12px', fontFamily: '"SF Mono", "JetBrains Mono", "Fira Code", "Cascadia Code", Consolas, Menlo, monospace' },
  reportCard: { backgroundColor: '#22252F', borderRadius: '4px', padding: '12px', borderLeft: '3px solid #3B82F6', marginBottom: '12px' },
  reportCardWarning: { backgroundColor: '#22252F', borderRadius: '4px', padding: '12px', borderLeft: '3px solid #F59E0B', marginBottom: '12px' },
  connectionInfoPanel: { backgroundColor: '#22252F', border: '1px solid #F59E0B', borderRadius: '6px', padding: '14px 16px', marginBottom: '10px', fontFamily: '"SF Mono", "JetBrains Mono", "Fira Code", "Cascadia Code", Consolas, Menlo, monospace' },
  connectionInfoBlock: { marginBottom: '12px', paddingBottom: '10px', borderBottom: '1px dashed #313742' },
  connectionInfoTitle: { fontSize: '14px', fontWeight: 700, color: '#E2B96E', marginBottom: '5px', letterSpacing: '0.035em' },
  connectionInfoRow: { display: 'flex', justifyContent: 'space-between', gap: '16px', fontSize: '12px', padding: '2px 0' },
  environmentBar: {
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: '16px',
    backgroundColor: '#22252F',
    border: '1px solid #313742',
    borderRadius: '6px',
    padding: '7px 12px',
    marginBottom: '8px',
  },
  environmentMeta: {
    display: 'flex',
    alignItems: 'center',
    gap: '10px',
    minWidth: 0,
  },
  environmentTitle: {
    color: '#E3E7EC',
    fontSize: '12px',
    fontFamily: 'var(--font-sans)',
    fontWeight: 500,
    textTransform: 'none',
    letterSpacing: '0.01em',
  },
  environmentHint: {
    color: '#A8AEB6',
    fontSize: '12px',
    fontFamily: 'var(--font-sans)',
    fontWeight: 400,
  },
  environmentActions: {
    display: 'flex',
    alignItems: 'center',
    gap: '6px',
    flexWrap: 'wrap',
    justifyContent: 'flex-end',
  },
  environmentButton: {
    backgroundColor: '#2A2F3A',
    border: '1px solid #414853',
    color: '#B5BAC2',
    padding: '5px 9px',
    borderRadius: '4px',
    fontSize: '12px',
    fontFamily: 'var(--font-sans)',
    fontWeight: 500,
    cursor: 'pointer',
    textTransform: 'none',
  },
  environmentDestroyButton: {
    backgroundColor: 'transparent',
    border: '1px solid #A85C62',
    color: '#D58E93',
    padding: '5px 9px',
    borderRadius: '4px',
    fontSize: '12px',
    fontFamily: 'var(--font-sans)',
    fontWeight: 500,
    cursor: 'pointer',
    textTransform: 'none',
  },
  environmentDisabledButton: {
    opacity: 0.4,
    cursor: 'not-allowed',
  },
  scopeWaiting: {
    marginLeft: 'auto',
    color: '#D7B66D',
    fontSize: '12px',
    fontFamily: 'var(--font-sans)',
    fontWeight: 500,
    whiteSpace: 'nowrap',
  }
};

// DEMO: which database action groups each menu item shows (DatabaseOperationsPanel groups),
// and the panel title. Monitor shows the observability tools instead.
const DEMO_OPS_GROUPS = {
  connect: ['operation'],
  workload: ['workload', 'insights'],
  failover: ['ha-test', 'recovery', 'replication'],
  assess: ['assessment'],
};
// The old three-column screen sized PlatformStatusPanel (leftTrack, 20%) and DiscoveryPanel
// (centerTrack, 60%) as shares of the whole page; in a DEMO menu item they fill their own box.
const DEMO_PANEL_STYLES = {
  ...styles,
  leftTrack: { ...styles.leftTrack, width: '100%' },
  centerTrack: { ...styles.centerTrack, width: '100%' },
};
const DEMO_OPS_TITLES = {
  connect: 'Deploy or destroy',
  workload: 'Workload',
  failover: 'Failover, recovery, replication',
  assess: 'Recovery and PITR assessment',
};

export default function App() {
  // dbplat-observe-mode: operating mode. Internal ids stay build/observe (URL ?mode=observe, API /api/v1/observe/):
  //   build   = "Platform Operations"  -- RunShore's own infrastructure (deploy, workload, assess, monitor, destroy)
  //   observe = "Customer Integration" -- customer databases, read-only (connect, discover, activity, assess, monitor)
  // Kept in the URL (?mode=observe&view=connect) so refresh and direct links keep it.
  const [appMode, setAppModeState] = useState(readAppMode);
  const [observeView, setObserveViewState] = useState(readObserveView);
  // Switching world keeps the same view where both worlds have it (Databases, Assess, ...);
  // a DEMO-only view switches to Databases in LIVE.
  const setAppMode = useCallback((mode, view) => {
    const cur = view || readObserveView();
    const next = mode === "learn" || mode === "inhouse" ? "connect" : mode === "observe" && DEMO_ONLY_VIEWS.includes(cur) ? "connect" : cur;
    setAdminCredentialsOpen(false);
    setAppModeState(mode);
    setObserveViewState(next);
    writeUrl(mode, next);
  }, []);
  const setObserveView = useCallback((view) => {
    setObserveViewState(view);
    writeUrl(readAppMode(), view);
  }, []);
  useEffect(() => {
    const onPop = () => { setAppModeState(readAppMode()); setObserveViewState(readObserveView()); };
    window.addEventListener("popstate", onPop);
    return () => window.removeEventListener("popstate", onPop);
  }, []);
  const { state, dispatch } = usePlatform();

  const domainScope = state.scope;
  const selectedDB = state.database.selected;
  const selectedTool = state.observability.selected;
  const dbAction = state.database.action;
  const obsAction = state.observability.action;
  const workloadStatus = getDatabaseWorkloadStatus(state.workload, selectedDB);
  const [registrationStatus, setRegistrationStatus] = useState(null);

  const {
    containerList,
    refresh,
    clearInventory,
    targetIsDeployed,
    selectedDBDeployed,
    selectedToolDeployed,
  } = useContainerInventory({
    selectedDB,
    selectedTool,
    domainScope,
  });
  
  useEffect(() => {
    let cancelled = false;

    const loadRegistrationStatus = async () => {
      if (
        !selectedDB ||
        selectedDB === "NONE" ||
        !selectedTool ||
        selectedTool === "NONE"
      ) {
        if (!cancelled) {
          setRegistrationStatus(null);
        }
        return;
      }
  
      try {
        const response = await fetch(
          `${BACKEND_ORIGIN}/api/v1/registration/status/${encodeURIComponent(
            selectedDB
          )}/${encodeURIComponent(selectedTool)}?scope=${encodeURIComponent(
            domainScope
          )}`
        );

        if (!response.ok) {
          throw new Error(
            `Registration status request failed: HTTP ${response.status}`
          );
        }
  
        const data = await response.json();

        if (!cancelled) {
          setRegistrationStatus(
            data.registered === true
              ? true
              : data.registered === false
                ? false
                : null
          );
        }
      } catch (error) {
        console.warn(
          "[registration] unable to determine registration state:",
          error
        );
  
        if (!cancelled) {
          setRegistrationStatus(null);
        }
      }
    };
  
    loadRegistrationStatus();
  
    const intervalId = setInterval(
      loadRegistrationStatus,
      5000
    );
  
    return () => {
      cancelled = true;
      clearInterval(intervalId);
    };
  }, [domainScope, selectedDB, selectedTool]);

  const [replicationStatus, setReplicationStatus] = useState(null);
  const [replicationDetail, setReplicationDetail] = useState("");

  useEffect(() => {
    let cancelled = false;

    const loadReplicationStatus = async () => {
      if (
        !selectedDB ||
        selectedDB === "NONE" ||
        domainScope !== "kubernetes"
      ) {
        if (!cancelled) {
          setReplicationStatus(null);
          setReplicationDetail("");
        }
        return;
      }

      const platform =
        selectedDB.toLowerCase() === "postgresql"
          ? "postgres"
          : selectedDB.toLowerCase();

      try {
        const response = await fetch(
          `${BACKEND_ORIGIN}/api/v1/platforms/kubernetes/replication/status/${encodeURIComponent(
            platform
          )}`
        );

        if (!response.ok) {
          throw new Error(
            `Replication status request failed: HTTP ${response.status}`
          );
        }

        const data = await response.json();

        if (!cancelled) {
          setReplicationStatus(
            data.active === true ? true : data.active === false ? false : null
          );
          setReplicationDetail(data.detail || "");
        }
      } catch (error) {
        console.warn(
          "[replication] unable to determine replication state:",
          error
        );

        if (!cancelled) {
          setReplicationStatus(null);
          setReplicationDetail("");
        }
      }
    };

    loadReplicationStatus();

    const replicationIntervalId = setInterval(loadReplicationStatus, 5000);

    return () => {
      cancelled = true;
      clearInterval(replicationIntervalId);
    };
  }, [domainScope, selectedDB]);

  const { checkWorkloadStatus } = useWorkloadStatus({
    selectedDB,
    domainScope,
  });

  const {
    containersRunning,
    handleScopeChange,
    scopeSwitching,
    pendingScope,
  } = useScopeManagement({
    containerList,
    domainScope,
    refresh,
  });

  const [activeTab, setActiveTab] = useState("CONTAINERS");
  const [refreshTrigger, setRefreshTrigger] = useState(false);
  const [copyFeedback, setCopyFeedback] = useState(false);
   const [teardownCheckResult, setTeardownCheckResult] = useState(null);
  const [teardownCheckLoading, setTeardownCheckLoading] = useState(false);

  const {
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
  } = usePipeline({
    setActiveTab,
    targetIsDeployed,
    synchronizeDockerEnvironment: refresh,
    checkWorkloadStatus,
  });

  // dbplat-host-indicator: which machine / repo answers this UI (MAC, LINUX, WINDOWS).
  const [hostInfo, setHostInfo] = useState(null);
  useEffect(() => {
    let alive = true;
    const load = () => getHostInfo()
      .then((data) => { if (alive) setHostInfo(data); })
      .catch(() => { if (alive) setHostInfo(null); });
    load();
    const timer = setInterval(load, 60000);
    return () => { alive = false; clearInterval(timer); };
  }, []);

  const workloadRunning = workloadStatus === 'RUNNING';
  const pipelineRunning = pipelineStatus === 'RUNNING';
  const [diagnosticsRunning, setDiagnosticsRunning] = useState(false);
  const [operationsConsoleOpen, setOperationsConsoleOpen] = useState(false);

  const handleRunDiagnostics = async () => {
    if (!selectedDB || selectedDB === "NONE" || diagnosticsRunning || pipelineRunning) return;

    setDiagnosticsRunning(true);
    setActiveTab("ACTIVITY");
    setActiveLogContext({
      type: "DATABASE",
      name: selectedDB,
      action: "DIAGNOSTICS",
      logStream: `RunShore read-only diagnostics\nDatabase: ${selectedDB}\nScope: ${domainScope}\n\nDiscovering pods and collecting Kubernetes diagnostics...`,
      status: "RUNNING",
    });

    try {
      const data = await runDatabaseDiagnostics({ database: selectedDB, scope: domainScope });
      const output = data.output || data.error || "Diagnostics completed without command output.";
      const failures = Array.isArray(data.results) ? data.results.filter((item) => !item.success).length : 0;
      setActiveLogContext({
        type: "DATABASE",
        name: selectedDB,
        action: "DIAGNOSTICS",
        logStream: `${output}\n\n[SUMMARY] Pods inspected: ${(data.pods || []).length}; commands failed: ${failures}.\n[INFO] Diagnostics are read-only; no cluster resources were changed.`,
        status: failures ? "WARNING" : "SUCCESS",
      });
    } catch (error) {
      setActiveLogContext({
        type: "DATABASE",
        name: selectedDB,
        action: "DIAGNOSTICS",
        logStream: `[DIAGNOSTICS ERROR] ${error instanceof Error ? error.message : String(error)}\n\n[INFO] No cluster resources were changed.`,
        status: "ERROR",
      });
    } finally {
      setDiagnosticsRunning(false);
    }
  };

  const {
    dbActionBlocked,
    isDatabaseActionBlocked,
    obsActionBlocked,
    isObservabilityActionBlocked,
    sybaseSplunkKubernetesUnsupported,
  } = useActionGuards({
    pipelineStatus,
    workloadStatus,
    domainScope,
    selectedDB,
    selectedTool,
    selectedDBDeployed,
    selectedToolDeployed,
    dbAction,
    obsAction,
  });

  const {
    connectionInfoOpen,
    connectionInfo,
    connectionInfoLoading,
    connectionInfoError,
    k8sConnectionInfo,
    toggleConnectionInfo,
  } = useConnectionInfo(domainScope);

  useEffect(() => {
    if (!connectionInfoOpen) {
      return undefined;
    }
    const onKeyDown = (event) => {
      if (event.key === "Escape") {
        toggleConnectionInfo();
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [connectionInfoOpen, toggleConnectionInfo]);

  useEffect(() => {
    if (appMode === "learn" && connectionInfoOpen) toggleConnectionInfo();
  }, [appMode, connectionInfoOpen, toggleConnectionInfo]);

  useTeardown({
    clearInventory,
    setActiveLogContext,
    setActiveTab,
    setTeardownCheckLoading,
    setTeardownCheckResult,
  });

  const {
    copyLogToClipboard,
  } = useClipboard({
    activeLogContext,
    setCopyFeedback,
  });

  // Full-stack reset (manage-stack.sh reset via ui/backend/routes/
  // admin.go's /reset-stack). Deliberately not routed through
  // executeAction/executeDirectTask like every other button -- that
  // reset kills and restarts the Go backend itself, so the backend
  // responds BEFORE triggering it rather than after, and this call may
  // legitimately see the connection drop instead of a normal response
  // even on full success. resettingStack only guards the button UI
  // (disabled + label while in flight); it does not reflect whether the
  // reset actually completed, since there's no reliable synchronous
  // signal for that.
  const [resettingStack, setResettingStack] = useState(false);
  const [adminCredentialsOpen, setAdminCredentialsOpen] = useState(false);

  useEffect(() => {
    if (!adminCredentialsOpen) {
      return undefined;
    }
    const onKeyDown = (event) => {
      if (event.key === "Escape") {
        setAdminCredentialsOpen(false);
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [adminCredentialsOpen]);
  const [environmentAction, setEnvironmentAction] = useState(null);
  const [environmentMessage, setEnvironmentMessage] = useState(null);
  // Structured progress for the selected cloud provider's live inventory audit.
  const [cloudInventoryProgress, setCloudInventoryProgress] = useState(null);

  const handleEnvironmentAction = async (action) => {
    if (!domainScope || environmentAction || (scopeSwitching && action !== "restart")) {
      return;
    }

    if (action === "shutdown") {
      const message =
        domainScope === "docker"
          ? "Shut down Docker Desktop?\n\nKubernetes databases are paused first (data kept), minikube stops, then Docker Desktop quits. This frees the machine's resources.\n\nUse DEPLOY to start again."
          : `Shut down ${String(domainScope).toUpperCase()}?\n\nDatabases are paused first (data kept), then the cluster stops to free resources.\n\nUse DEPLOY to start again.`;
      if (!window.confirm(message)) {
        return;
      }
    }

    if (action === "destroy") {
      const confirmed = window.confirm(
        `Destroy the ${domainScope} execution environment?\n\n` +
          "This is destructive and is separate from database and observability workload destruction. Continue?"
      );

      if (!confirmed) {
        return;
      }
    }

    const actionLabel = action === "resource-inventory"
      ? "Resource Inventory"
      : action === "cleanup-validation"
        ? "Cleanup Validation"
        : action.charAt(0).toUpperCase() + action.slice(1);
    setEnvironmentAction(action);
    setEnvironmentMessage(null);
    if (action === "verify" && ["aws", "azure", "gcp"].includes(domainScope)) {
      setCloudInventoryProgress(null);
    }

    // FIX: previously this function only ever showed the initial
    // "Execution started." message and then stopped -- the backend's
    // async execution genuinely runs to completion (success or error),
    // but nothing polled for that. The user had no way to know whether
    // an action was still running, had succeeded, or had failed without
    // manually checking outside the UI (e.g. `limactl list`). The
    // backend already exposes GET /api/v1/environment/status/:execution_id
    // (execution.GetExecution) with live-tailed log output while running
    // and a real terminal status ("success" | "error") once done -- this
    // was simply never called. Polling logic below is new; the original
    // POST call and its immediate response handling are unchanged.
    const showProgress = (logStream, status) => {
      setActiveLogContext({
        type: "ENVIRONMENT",
        name: domainScope.toUpperCase(),
        action: actionLabel.toUpperCase(),
        logStream,
        status,
        timed: true, // dbplat-run-timer
      });
      setActiveTab("ACTIVITY");
    };

    const pollExecution = async (executionId) => {
      const POLL_INTERVAL_MS = 2000;
      // Cloud clusters (EKS/AKS/GKE) routinely take 10-20 minutes to create or
      // destroy; local environments are much quicker.
      const MAX_POLL_MS =
        (["aws", "azure", "gcp"].includes(domainScope) ? 45 : 15) * 60 * 1000;
      // upper bound; VM/Minikube deploy in particular can genuinely
      // take several minutes (multiple VMs booting from scratch).
      const startedPolling = Date.now();

      while (Date.now() - startedPolling < MAX_POLL_MS) {
        await new Promise((resolve) =>
          setTimeout(resolve, POLL_INTERVAL_MS)
        );

        let statusResponse;

        try {
          statusResponse = await fetch(
            `${BACKEND_ORIGIN}/api/v1/environment/status/${encodeURIComponent(
              executionId
            )}`
          );
        } catch {
          // Transient network hiccup while polling -- keep trying rather
          // than treating one failed poll as the execution itself failing.
          continue;
        }

        let statusData = null;

        try {
          statusData = await statusResponse.json();
        } catch {
          continue;
        }

        if (!statusResponse.ok || !statusData) {
          continue;
        }

        // The Go status endpoint derives inventory progress from the live log.
        if (statusData.inventory) {
          setCloudInventoryProgress(statusData.inventory);
        }

        if (statusData.status === "running") {
          showProgress(
            statusData.output ||
              `${actionLabel} for ${domainScope}...`,
            "running"
          );
          continue;
        }

        // Terminal state reached -- "success" or "error".
        const finalOutput =
          statusData.output ||
          (statusData.status === "success"
            ? `${actionLabel} for ${domainScope} completed successfully.`
            : `[ERROR] ${statusData.error || "Execution failed."}`);

        setEnvironmentMessage(finalOutput);
        showProgress(finalOutput, statusData.status);
        return;
      }

      // Timed out waiting -- say so plainly rather than leaving the last
      // "running" message displayed forever with no indication anything
      // is wrong.
      showProgress(
        `[WARNING] ${domainScope} environment ${action} is still running after ` +
        `${Math.round(MAX_POLL_MS / 60000)} minutes. Progress continues in the execution ` +
        "log; the result will appear here when it finishes. Re-run the relevant Cloud Audit operation to confirm.",
        "running"
      );

      // Keep following quietly in the background (every 30s, up to 60 more
      // minutes) so the final result is not lost when the wait above ends.
      const followLater = async () => {
        const until = Date.now() + 60 * 60 * 1000;
        while (Date.now() < until) {
          await new Promise((resolve) => setTimeout(resolve, 30000));
          try {
            const r = await fetch(
              `${BACKEND_ORIGIN}/api/v1/environment/status/${encodeURIComponent(executionId)}`
            );
            const d = await r.json();
            if (d?.inventory) setCloudInventoryProgress(d.inventory);
            if (d && d.status && d.status !== "running") {
              const out = d.output || `${domainScope} environment ${action} finished: ${d.status}`;
              setEnvironmentMessage(out);
              showProgress(out, d.status);
              return;
            }
          } catch {
            // transient -- keep following
          }
        }
      };
      followLater();
    };

    try {
      const response = await fetch(
        `${BACKEND_ORIGIN}/api/v1/environment/${action}/${encodeURIComponent(domainScope)}`,
        { method: "POST" }
      );

      let data = null;

      try {
        data = await response.json();
      } catch {
        data = null;
      }

      if (!response.ok) {
        throw new Error(
          data?.error ||
            data?.message ||
            `Environment ${action} request failed: HTTP ${response.status}`
        );
      }

      if (data?.inventory) {
        setCloudInventoryProgress(data.inventory);
      }

      const message =
        data?.message ||
        data?.status ||
        `Environment ${action} request accepted for ${domainScope}.`;

      setEnvironmentMessage(message);
      showProgress(message, "running");

      if (data?.execution_id) {
        await pollExecution(data.execution_id);
      }
    } catch (error) {
      const message =
        error instanceof Error ? error.message : String(error);

      setEnvironmentMessage(message);
      showProgress(`[ERROR] ${message}`, "error");
    } finally {
      setEnvironmentAction(null);
    }
  };

  // After a stack reset the backend, proxy AND Vite all restart, so the page
  // must reload. Wait for the restart to begin (backend goes down), then for
  // backend + Vite to answer again, then reload. Falls back to loadScopeData().
  const waitForStackThenReload = async () => {
    const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
    const isUp = async (url) => {
      try {
        await fetch(url, { mode: "no-cors", cache: "no-store" });
        return true;
      } catch {
        return false;
      }
    };
    const backendUrl = `${BACKEND_ORIGIN}/api/v1/scope`;
    for (let i = 0; i < 15 && (await isUp(backendUrl)); i += 1) {
      await sleep(1000);
    }
    for (let i = 0; i < 90; i += 1) {
      if ((await isUp(backendUrl)) && (await isUp(`${window.location.origin}/`))) {
        window.location.reload();
        return;
      }
      await sleep(1000);
    }
    loadScopeData();
  };

  const handleResetStack = async () => {
    if (
      !window.confirm(
        "This restarts the entire application stack (proxy, frontend, backend). Continue?"
      )
    ) {
      return;
    }

    setResettingStack(true);

    try {
      // The reset restarts the proxy that is serving this very request, so
      // the connection can be left hanging. Abort after 10s so the button
      // always clears and the auto-reload below takes over.
      const controller = new AbortController();
      const timeoutId = setTimeout(() => controller.abort(), 10000);
      let data;
      try {
        const response = await fetch(
          `${PROXY_ORIGIN}/api/admin/reset-stack`,
          { method: "POST", signal: controller.signal }
        );
        data = await response.json();
      } finally {
        clearTimeout(timeoutId);
      }

      setActiveLogContext({
        type: "ADMIN",
        name: "SYSTEM",
        action: "RESET",
        logStream:
          data.output ||
          "[INFO] Reset triggered. Reload the page in a few seconds.",
      });
    } catch (error) {
      const message =
        error instanceof Error ? error.message : String(error);

      setActiveLogContext({
        type: "ADMIN",
        name: "SYSTEM",
        action: "RESET",
        logStream: `[INFO] Reset request sent, but the connection dropped before a response came back -- this is expected if the backend was already restarting. Reload the page in a few seconds. (${message})`,
      });
      } finally {
      setActiveTab("ACTIVITY");
      setResettingStack(false);
      // Give the backend a moment to actually restart before the first
      // retry attempt -- avoids burning the first 1-2 retries against
      // a server that's still definitely down.
      waitForStackThenReload();
    }
  };

  const {
    scoreboard,
    scoreboardScopes,
    scoreboardLoading,
    scoreboardError,
    resetScoreboard,
    refreshScoreboard,
  } = useScoreboard();

  // ADDED (this session): auto-refresh the scoreboard whenever a
  // pipeline run genuinely finishes (RUNNING -> IDLE), so it reflects
  // new evidence without requiring a manual Refresh click. Uses a ref
  // to track the previous status specifically so this only fires on
  // the real transition, not on every render where status happens to
  // already be IDLE (which would cause needless repeated refreshes).
  // Fully additive -- does not modify any existing effect or state.
  const previousPipelineStatusRef = useRef(pipelineStatus);
  useEffect(() => {
    const wasRunning = previousPipelineStatusRef.current === "RUNNING";
    const isNowIdle = pipelineStatus === "IDLE";
    if (wasRunning && isNowIdle) {
      if (typeof refreshScoreboard === "function") refreshScoreboard();
      window.dispatchEvent(new Event("dbplat:containers-refresh"));
      window.dispatchEvent(new Event("dbplat:databases-refresh"));
    }
    previousPipelineStatusRef.current = pipelineStatus;
  }, [pipelineStatus, refreshScoreboard]);

  // Real scope hierarchy from the backend contract (GET
  // FIX (this session): CONFIRMED ROOT CAUSE of "Reset Stack empties the
  const [scopeOptions, setScopeOptions] = useState([]);

  // scope selector entirely." Both the scopeOptions fetch and the
  // getScope() reconciliation fetch below previously ran with a [] dep
  // array -- mount-only, no retry. handleResetStack restarts the Go
  // backend but never re-triggered either fetch. If the backend hadn't
  // finished restarting by the time these effects (re-)ran, both failed
  // silently (console.warn only), leaving scopeOptions as [] forever --
  // which is exactly why the radio row rendered with zero options, and
  // why domainScope fell back to initialState.js's hardcoded "docker"
  // default. Retrying with backoff, and explicitly re-calling this after
  // a reset, closes the exact race the existing reset-stack comment
  // already flagged as a known risk but never actually handled here.
  const loadScopeData = useCallback(async (retries = 6, delayMs = 2000) => {
    for (let attempt = 0; attempt < retries; attempt++) {
        try {
            const [optionsData, scopeData] = await Promise.all([
                getScopeOptions(),
                getScope(),
            ]);

            if (Array.isArray(optionsData?.options)) {
                setScopeOptions(optionsData.options);
            }
            if (scopeData?.scope?.provider) {
                dispatch({
                    type: "SET_SCOPE",
                    scope: scopeData.scope.provider,
                });
            }
            return true;
        } catch (err) {
            console.warn(
                `[scope] load attempt ${attempt + 1}/${retries} failed:`,
                err
            );
            if (attempt < retries - 1) {
                await new Promise((resolve) => setTimeout(resolve, delayMs));
            }
        }
    }
    console.warn("[scope] giving up after retries -- backend may be down.");
    return false;
}, [dispatch]);

useEffect(() => {
    loadScopeData();
}, [loadScopeData]);

  // Derived from the fetched hierarchy, not a second hardcoded provider
  // list -- true when domainScope belongs to the "cloud" environment
  // group returned by the backend.
  const isCloudScope = scopeOptions
    .find((opt) => opt.environment === "cloud")
    ?.providers?.some((p) => p.id === domainScope) ?? false;

  // Dispatch table for the Containers tab — the direct equivalent of a
  // bash `case "$domainScope" in ... esac` that calls the relevant
  // display function per branch. Centralizes what used to be scattered
  // inline `domainScope === 'docker' ? ... : ...` ternaries across this
  // block, so adding a provider later (Azure/GCP) is one new entry here
  // rather than hunting down every conditional site by hand.
  const {
    renderContainersTab,
  } = useContainersTab({
    styles,
    domainScope,
    containerList,
  });
   return (
    <main className="runshore-refined-ui" style={styles.consoleApp}>
      <style data-runshore-typography="v3">{`
        /* One interface font for the whole page (styles/tokens.css, which defined it, is not imported). */
        :root { --font-sans: system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; }
        /* RunShore typography: one scale. 12px for all text and controls,
           18px page title, 11px for the small SCOPE / PLATFORM captions. */
        .runshore-refined-ui {
          color: #EBEEF1;
          font-family: var(--font-sans) !important;
          font-size: 12px !important;
          font-weight: 400 !important;
          line-height: 1.45;
        }
        .runshore-refined-ui button,
        .runshore-refined-ui select,
        .runshore-refined-ui input,
        .runshore-refined-ui label {
          font-family: var(--font-sans) !important;
          font-size: 12px !important;
          letter-spacing: 0.005em !important;
        }
        .runshore-refined-ui button {
          font-weight: 500 !important;
          text-transform: none !important;
        }
        .runshore-refined-ui select,
        .runshore-refined-ui input,
        .runshore-refined-ui label { font-weight: 400 !important; }
        .runshore-refined-ui h1 {
          font-size: 18px !important;
          font-weight: 500 !important;
          letter-spacing: 0.01em !important;
        }
        .runshore-refined-ui h2,
        .runshore-refined-ui h3 {
          font-size: 12px !important;
          font-weight: 500 !important;
          letter-spacing: 0.045em !important;
        }
        .runshore-refined-ui strong,
        .runshore-refined-ui b,
        .runshore-refined-ui [style*="font-weight: bold"],
        .runshore-refined-ui [style*="font-weight: 700"],
        .runshore-refined-ui [style*="font-weight: 600"] { font-weight: 500 !important; }
        .runshore-refined-ui [style*="font-size: 13px"],
        .runshore-refined-ui [style*="font-size: 11px"],
        .runshore-refined-ui [style*="font-size: 10px"] { font-size: 12px !important; }
        .runshore-refined-ui .terminalBody,
        .runshore-refined-ui .terminalStream,
        .runshore-refined-ui pre,
        .runshore-refined-ui code {
          font-family: "SF Mono", "JetBrains Mono", "Fira Code", Consolas, Menlo, monospace !important;
          font-size: 12px !important;
          font-weight: 400 !important;
        }
        .runshore-refined-ui .runshore-top-scope-platform > div > div:first-child {
          font-size: 11px !important;
        }
        /* Right-hand button rows (top bar + PLATFORM): same width, equal buttons, edges line up. */
        .runshore-refined-ui .runshore-btn-row { display: flex; gap: 6px; width: 500px; }
        .runshore-refined-ui .runshore-btn-row button { flex: 1 1 0; min-width: 0; }
      `}</style>
      <PipelineModal
        styles={styles}
        modalActive={modalActive}
        pendingTask={pendingTask}
        domainScope={domainScope}
        clusterConfirmInput={clusterConfirmInput}
        setClusterConfirmInput={setClusterConfirmInput}
        abortPipelineTask={abortPipelineTask}
        executePipelineTask={executePipelineTask}
      />

      {operationsConsoleOpen && (
        <OperationsConsoleModal
          scope={domainScope}
          onClose={() => setOperationsConsoleOpen(false)}
        />
      )}


      {/* dbplat-top-bar: one style for every top control -- a status strip (chips left, tools
          right), then SCOPE tabs left and PLATFORM actions right. Same height (30 px), same type. */}
      {(() => {
        const btn = {
          height: '30px', padding: '0 12px', margin: 0, boxSizing: 'border-box',
          display: 'inline-flex', alignItems: 'center', justifyContent: 'center', whiteSpace: 'nowrap',
          fontFamily: 'var(--font-sans, system-ui, sans-serif)', fontSize: '12px', fontWeight: 500,
          letterSpacing: '0.06em', textTransform: 'uppercase', lineHeight: 1,
          background: 'var(--panel-header-bg, #34393E)', color: 'var(--color-text-primary, #E3E7EC)',
          border: '1px solid var(--border-low, #4A5058)', borderRadius: '4px', cursor: 'pointer',
        };
        const off = { opacity: 0.45, cursor: 'not-allowed' };
        const cap = { fontSize: '12px', letterSpacing: '0.08em', textTransform: 'uppercase', color: 'var(--color-text-muted, #A4AAB3)', marginBottom: '4px' };
        const chip = { ...styles.badge, height: '26px', boxSizing: 'border-box', display: 'inline-flex', alignItems: 'center', gap: '4px', fontSize: '12px' };
        const envActions = ['deploy', ...(isCloudScope ? [] : ['verify', 'restart', 'shutdown'])];
        const envBusy = Boolean(environmentAction) || scopeSwitching;
        return (
          <>
            <section className="runshore-top-status" style={{ ...styles.ribbon, justifyContent: 'space-between', alignItems: 'center', gap: '8px', padding: '7px 10px', marginBottom: '10px' }}>
              <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap', alignItems: 'center' }}>
                {/* Compact header: the RunShore name sits in the status row (no separate title and tagline lines). */}
                <h1 title="RunShore Database Assessment Platform: Assess · Observe · Learn · Decide" style={{ display: 'flex', alignItems: 'center', gap: '8px', margin: '0 8px 0 0', fontSize: '14px', fontWeight: 700, color: '#EBEEF1', letterSpacing: '0.01em' }}>
                  <svg width="20" height="20" viewBox="0 0 24 24" fill="none" aria-hidden="true" style={{ flex: 'none' }}>
                    <rect x="1.5" y="1.5" width="21" height="21" rx="5" fill="#1B2B3D" stroke="#4B8DCC" strokeWidth="1.5" />
                    <path d="M5 10.5c2.3-2 4.7-2 7 0s4.7 2 7 0" stroke="#4B8DCC" strokeWidth="1.8" strokeLinecap="round" />
                    <path d="M5 15.5c2.3-2 4.7-2 7 0s4.7 2 7 0" stroke="#10B981" strokeWidth="1.8" strokeLinecap="round" />
                  </svg>
                  <span>RunShore</span>
                </h1>
                <span style={chip} title={hostInfo ? `${hostInfo.hostname} -- ${hostInfo.repo}` : 'The proxy (port 9999) is not answering'}>HOST: <strong style={{color: hostInfo?.kind === 'MAC' ? '#A78BFA' : hostInfo?.kind === 'WINDOWS' ? '#22D3EE' : hostInfo?.kind === 'LINUX' ? '#F59E0B' : '#EF4444'}}>{hostInfo ? `${hostInfo.kind}${hostInfo.detail ? ' ' + hostInfo.detail : ''}${hostInfo.branch ? ' · ' + hostInfo.branch : ''}` : '?'}</strong></span>
                <span style={chip}>ENVIRONMENT: <strong style={{color: '#10B981'}}>{isCloudScope ? 'CLOUD' : 'LOCAL'}</strong></span>
                <span style={chip}>SCOPE: <strong style={{color: '#3B82F6'}}>{String(domainScope || '').toUpperCase()}</strong></span>
                <span style={chip}>ENGINE: <strong>{containerList.length > 0 ? 'ACTIVE' : 'NONE'}</strong></span>
                <span style={chip}>TELEMETRY: <strong>{containerList.some(c => c.name.includes('pmm')) ? 'ACTIVE' : 'NONE'}</strong></span>
              </div>
              {appMode !== 'learn' && (
              <div className="runshore-btn-row" style={{ alignItems: 'center' }}>
                <button type="button" style={btn} onClick={toggleConnectionInfo}>
                  {connectionInfoOpen ? 'Hide Connection Info' : 'Connection Info'}
                </button>
                <button type="button" style={btn} onClick={() => setAdminCredentialsOpen(!adminCredentialsOpen)}>
                  {adminCredentialsOpen ? 'Hide admin' : 'Admin'}
                </button>
                {/* dbplat-free-disk: read-only disk report in ACTIVITY (every scope) */}
                <button
                  type="button"
                  style={btn}
                  onClick={async () => {
                    const show = (logStream) => setActiveLogContext({
                      type: "ADMIN", name: "SYSTEM", action: "DISK SPACE", logStream,
                    });
                    show("Checking disk space -- up to a minute (Docker measures every volume)...");
                    setActiveTab("ACTIVITY");
                    try {
                      const response = await fetch(`${BACKEND_ORIGIN}/api/v1/disk-space`);
                      const data = await response.json();
                      show(data.output || data.error || "No output from the disk check.");
                    } catch (error) {
                      show(`[ERROR] Could not run the disk check: ${error instanceof Error ? error.message : String(error)}`);
                    }
                  }}
                >
                  Disk Space
                </button>
                <button
                  type="button"
                  style={{ ...btn, color: '#F59E0B', borderColor: '#B7791F', ...(resettingStack ? off : {}) }}
                  onClick={handleResetStack}
                  disabled={resettingStack}
                >
                  {resettingStack ? 'Resetting…' : 'Reset Stack'}
                </button>
              </div>
              )}
            </section>

            {/* dbplat-observe-mode: one row. CUSTOMER | INHOUSE on the left; in DEMO also Scope and,
                on the right, the Platform actions. The LIVE/DEMO meaning is in each button's tooltip. */}
            <section className="runshore-top-scope-platform" style={{ display: 'flex', alignItems: 'flex-end', justifyContent: 'flex-start', gap: '24px', flexWrap: 'wrap', marginBottom: '12px', padding: '0 11px', boxSizing: 'border-box' }}>
              <div>
                <div style={cap}>WORKSPACE</div>
                <div role="radiogroup" aria-label="Workspace" style={{ display: 'flex', gap: '6px' }}>
                  {[{ id: 'observe', label: 'CUSTOMER', desc: "Customer-owned databases. Administration is opened when requested; database access remains read-only.", accent: '#12261E', border: '#1F5133', fg: '#56D364' },
                    { id: 'inhouse', label: 'INHOUSE', desc: 'Restore a customer-supplied database dump into a RunShore database. Choose the target version; a newer target upgrades.', accent: '#1F2A3A', border: '#2E4A66', fg: '#79B8FF' },
                    { id: 'build', label: 'DEMO', desc: 'Every RunShore action, as in V1, on RunShore-deployed databases: deploy, workload, failover / PITR, assess, monitor.', accent: '#2D2410', border: '#5C4813', fg: '#E3B341' }].map((m) => {
                    const on = appMode === m.id;
                    return (
                      <button key={m.id} type="button" role="radio" aria-checked={on} title={m.desc}
                        onClick={() => { if (!on) setAppMode(m.id); }}
                        style={{
                          ...btn, minWidth: '78px', fontWeight: on ? 600 : 400,
                          ...(on ? { background: m.accent, borderColor: m.border, color: m.fg } : {}),
                        }}>
                        {m.label}
                      </button>
                    );
                  })}
                </div>
              </div>
            {appMode === 'build' && (
              <>
              <div>
                <div style={cap}>Scope</div>
                <div style={{ display: 'flex', alignItems: 'center', gap: '12px' }}>
                  <div role="radiogroup" aria-label="Scope" style={{ display: 'flex', gap: '6px' }}>
                    {scopeOptions.flatMap((group) => group.providers).map((provider, i) => {
                      const on = domainScope === provider.id;
                      return (
                        <button
                          key={provider.id}
                          type="button"
                          role="radio"
                          aria-checked={on}
                          disabled={scopeSwitching}
                          onClick={() => { if (!on) handleScopeChange(provider.id); }}
                          style={{
                            ...btn, minWidth: '78px',
                            ...(on ? { background: '#2E4A66', color: '#FFFFFF', fontWeight: 600 } : {}),
                            ...(scopeSwitching ? off : {}),
                          }}
                        >
                          {provider.label}
                        </button>
                      );
                    })}
                  </div>
                  {scopeSwitching && (
                    <span style={styles.scopeWaiting}>
                      PLEASE WAIT — SWITCHING TO{' '}
                      {pendingScope?.toUpperCase() || 'SCOPE'}
                    </span>
                  )}
                </div>
              </div>

              <div style={{ marginLeft: 'auto' }}>
                <div style={{ ...cap, textAlign: 'right' }}>Platform</div>
                <div className="runshore-btn-row" style={{ alignItems: 'center' }}>
                  <div style={{ display: 'contents' }}>
                    {envActions.map((action, i) => (
                      <button
                        key={action}
                        type="button"
                        style={{ ...btn, minWidth: '78px', ...(envBusy ? off : {}) }}
                        onClick={() => handleEnvironmentAction(action)}
                        disabled={envBusy}
                      >
                        {environmentAction === action ? `⏳ ${action.charAt(0).toUpperCase() + action.slice(1)}` : action.charAt(0).toUpperCase() + action.slice(1)}
                      </button>
                    ))}
                  </div>
                  {isCloudScope && (
                    <select
                      id="cloud-audit-select"
                      aria-label="Cloud Audit operation"
                      title="Inspect cloud resources or validate cleanup state."
                      style={{
                        ...styles.formSelect,
                        padding: "4px 8px",
                        flex: "1 1 0",
                        minWidth: 0,
                        width: 0,
                        boxSizing: "border-box",
                      }}
                      defaultValue=""
                      disabled={envBusy}
                      onChange={(event) => {
                        // Capture the operation and reset the selector so it can
                        // be selected again after the previous execution finishes.
                        const action = event.currentTarget.value;
                        event.currentTarget.value = "";
                        if (action) {
                          handleEnvironmentAction(action);
                        }
                      }}
                    >
                      <option value="">Cloud Audit</option>
                      <option value="resource-inventory">Resource Inventory</option>
                      <option value="cleanup-validation">Cleanup Validation</option>
                    </select>
                  )}

                <button
                    type="button"
                    style={{
                      ...btn, minWidth: '78px', color: '#F0B1B1', borderColor: '#C66A6A',
                      ...(domainScope === 'docker' || envBusy ? off : {}),
                    }}
                    onClick={() => handleEnvironmentAction('destroy')}
                    disabled={domainScope === 'docker' || envBusy}
                    title={
                      domainScope === 'docker'
                        ? 'Docker Desktop is host-managed; environment destroy is unsupported.'
                        : 'Destroy the selected execution environment.'
                    }
                  >
                    {environmentAction === 'destroy' ? '⏳ Destroy' : 'Destroy'}
                  </button>
                </div>
              </div>
              </>
            )}
            </section>

            

            {isCloudScope && teardownCheckResult && (
              <section style={{ display: 'flex', justifyContent: 'flex-end', marginBottom: '8px' }}>
                <div
                  style={{
                    width: '420px',
                    maxWidth: '92vw',
                    padding: '8px 10px',
                    backgroundColor: '#22252F',
                    border: `1px solid ${
                      teardownCheckResult.allClean ? '#10B981' : '#EF4444'
                    }`,
                    borderRadius: '4px',
                    fontSize: '12px',
                  }}
                >
                  {teardownCheckResult.checks.map((check, index) => (
                    <div
                      key={index}
                      style={{
                        padding: '4px 0',
                        display: 'flex',
                        justifyContent: 'space-between',
                        borderBottom: '1px dashed #313742',
                      }}
                    >
                      <span
                        style={{
                          color: check.clean ? '#10B981' : '#EF4444',
                        }}
                      >
                        {check.clean ? '✓' : '✗'} {check.name}
                      </span>

                      <span
                        style={{
                          color: '#A4AAB3',
                          textAlign: 'right',
                          marginLeft: '10px',
                        }}
                      >
                        {check.detail}
                      </span>
                    </div>
                  ))}

                  <div
                    style={{
                      marginTop: '8px',
                      fontWeight: 'bold',
                      color: teardownCheckResult.allClean
                        ? '#10B981'
                        : '#EF4444',
                    }}
                  >
                    {teardownCheckResult.allClean
                      ? '✓ All clear — nothing found still running.'
                      : '✗ Resources are still present — review the checks above.'}
                  </div>

                  {teardownCheckResult.note && (
                    <div
                      style={{
                        marginTop: '6px',
                        color: '#A4AAB3',
                        fontSize: '12px',
                      }}
                    >
                      {teardownCheckResult.note}
                    </div>
                  )}
                </div>
              </section>
            )}
          </>
        );
      })()}

       {connectionInfoOpen && appMode !== 'learn' && (
        <div style={styles.modalOverlay} onClick={toggleConnectionInfo}>
          <div
            style={{ ...styles.modalWindow, width: '920px', maxWidth: '92vw', maxHeight: '82vh', display: 'flex', flexDirection: 'column' }}
            onClick={(event) => event.stopPropagation()}
          >
            <div style={{ padding: '10px 16px', borderBottom: '1px solid #313742', display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <span style={{ color: '#F9FAFB', fontSize: '12px', fontWeight: 'bold', letterSpacing: '0.06em' }}>Connection Info</span>
              <button type="button" style={styles.btnRefresh} onClick={toggleConnectionInfo}>✕ Close</button>
            </div>
            <div style={{ overflowY: 'auto', padding: '12px 16px' }}>
              <ConnectionInfoPanel
        styles={styles}
        connectionInfoOpen={connectionInfoOpen}
        connectionInfoLoading={connectionInfoLoading}
        connectionInfoError={connectionInfoError}
        connectionInfo={connectionInfo}
        k8sConnectionInfo={k8sConnectionInfo}
        domainScope={domainScope}
        isCloudScope={isCloudScope}
      />
            </div>
          </div>
        </div>
      )}

      {adminCredentialsOpen && appMode !== 'learn' && (
        <div style={styles.modalOverlay} onClick={() => setAdminCredentialsOpen(false)}>
          <div
            style={{ ...styles.modalWindow, width: '920px', maxWidth: '92vw', maxHeight: '82vh', display: 'flex', flexDirection: 'column' }}
            onClick={(event) => event.stopPropagation()}
          >
            <div style={{ padding: '10px 16px', borderBottom: '1px solid #313742', display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <span style={{ color: '#F9FAFB', fontSize: '12px', fontWeight: 'bold', letterSpacing: '0.06em' }}>Admin</span>
              <button type="button" style={styles.btnRefresh} onClick={() => setAdminCredentialsOpen(false)}>✕ Close</button>
            </div>
            <div style={{ overflowY: 'auto', padding: '12px 16px' }}>
              {appMode === 'observe' ? (
                <CustomerDatabasesPanel styles={styles} onDemoRegistrationAction={runDemoRegistrationAction} />
              ) : (
                <AdminCredentialsPanel
        styles={styles}
        adminCredentialsOpen={adminCredentialsOpen}
        domainScope={domainScope}
        selectedDB={selectedDB}
      />
              )}
            </div>
          </div>
        </div>
      )}

      {/* dbplat-observe-mode: one layout for LIVE and DEMO. In DEMO each menu item adds its own actions
          (demoView): no separate Environment screen, nothing shown twice. */}
      {appMode === 'learn' ? (
        <DemoExperience />
      ) : appMode === 'inhouse' ? (
        <InhouseImportPanel styles={styles} />
      ) : (
      <ObserveWorkspace
        key={appMode}
        styles={styles}
        world={appMode === 'observe' ? 'live' : 'demo'}
        view={observeView}
        onViewChange={setObserveView}
        onWorldChange={setAppMode}
        onRegistrationAction={runDemoRegistrationAction} // runshore-registration-v1
        onToolAction={runObservabilityToolAction} // runshore-tool-guard-v1
        isToolRunning={targetIsDeployed}
        demoView={(view, sharedPanel) => {
          const ops = DEMO_OPS_GROUPS[view] || null;
          if (!ops && view !== 'monitor') return null;
          const opsColumn = (
            <>
                {ops && (
                  <DatabaseOperationsPanel
                    groups={ops}
                    title={DEMO_OPS_TITLES[view]}
                    styles={styles}
                    selectedDB={selectedDB}
                    pipelineStatus={pipelineStatus}
                    selectedDBDeployed={selectedDBDeployed}
                    dbActionBlocked={dbActionBlocked}
                    isDatabaseActionBlocked={isDatabaseActionBlocked}
                    domainScope={domainScope}
                    handleDatabaseExecution={handleDatabaseExecution}
                    diagnosticsAvailable={activeLogContext?.action === "DIAGNOSTICS"}
                    diagnosticsOutput={
                      activeLogContext?.action === "DIAGNOSTICS"
                        ? activeLogContext.logStream || ""
                        : ""
                    }
                  />
                )}
                {view === 'monitor' && (
                  <ObservabilityOperationsPanel
                    styles={styles}
                    selectedTool={selectedTool}
                    obsAction={obsAction}
                    pipelineStatus={pipelineStatus}
                    selectedToolDeployed={selectedToolDeployed}
                    registrationStatus={registrationStatus}
                    obsActionBlocked={obsActionBlocked}
                    isObservabilityActionBlocked={isObservabilityActionBlocked}
                    sybaseSplunkKubernetesUnsupported={
                      sybaseSplunkKubernetesUnsupported
                    }
                    domainScope={domainScope}
                    handleObservabilityExecution={handleObservabilityExecution}
                  />
                )}
            </>
          );
          const discovery = (
            <DiscoveryPanel
                  styles={DEMO_PANEL_STYLES}
                  activeTab={activeTab}
                  setActiveTab={setActiveTab}
                  refreshTrigger={refreshTrigger}
                  copyFeedback={copyFeedback}
                  copyLogToClipboard={copyLogToClipboard}
                  activeLogContext={activeLogContext}
                  setActiveLogContext={setActiveLogContext}
                  logHistory={logHistory} // dbplat-activity-history
                  selectedRunKey={selectedRunKey}
                  selectActivityRun={selectActivityRun}
                  domainScope={domainScope}
                  cloudInventoryProgress={cloudInventoryProgress}
                  containerList={containerList}
                  scoreboard={scoreboard}
                  scoreboardScopes={scoreboardScopes}
                  scoreboardLoading={scoreboardLoading}
                  scoreboardError={scoreboardError}
                  resetScoreboard={resetScoreboard}
                  refreshScoreboard={refreshScoreboard}
                  selectedDB={selectedDB}
                  pipelineStatus={pipelineStatus}
                  onOpenOperationsConsole={() => setOperationsConsoleOpen(true)}
                  onRunDiagnostics={handleRunDiagnostics}
                  diagnosticsRunning={diagnosticsRunning}
                />
          );
          // runshore-relocate-status-v1: DEMO Databases is three columns. The Databases table and
          // the Activity panel share the centre column (they line up); Platform Status has the
          // whole right column, so the Activity panel rises to sit under the table.
          if (view === 'connect') {
            return {
              embedsShared: true,
              node: (
                <div style={{ display: 'grid', gridTemplateColumns: 'minmax(240px, 280px) minmax(0, 1fr) minmax(220px, 260px)', gap: '16px', alignItems: 'start', minWidth: 0 }}>
                  <div style={{ display: 'flex', flexDirection: 'column', gap: '16px', minWidth: 0 }}>{opsColumn}</div>
                  <div style={{ display: 'flex', flexDirection: 'column', gap: '16px', minWidth: 0 }}>
                    {sharedPanel}
                    {discovery}
                  </div>
                  <div style={{ minWidth: 0 }}>
                  <PlatformStatusPanel
                    compact
                    styles={styles}
                    domainScope={domainScope}
                    isCloudScope={isCloudScope}
                    containerList={containerList}
                    selectedDB={selectedDB}
                    selectedDBDeployed={selectedDBDeployed}
                    selectedTool={selectedTool}
                    dbAction={dbAction}
                    workloadStatus={workloadStatus}
                    pipelineStatus={pipelineStatus}
                    registrationStatus={registrationStatus}
                    replicationStatus={replicationStatus}
                    replicationDetail={replicationDetail}
                  />
                  </div>
                </div>
              ),
            };
          }
          return (
            <div style={{ display: 'flex', gap: '16px', alignItems: 'stretch', flexWrap: 'wrap' }}>
              <div style={{ flex: '0 1 280px', minWidth: '240px', display: 'flex', flexDirection: 'column', gap: '16px' }}>
                {opsColumn}
              </div>
              <div style={{ flex: '1 1 480px', minWidth: 0, display: 'flex', flexDirection: 'column' }}>
                {discovery}
              </div>
            </div>
          );
        }}
      />
      )}
    </main>
  );
}
RS_EOF_FILE
  cat > "$WORK/new/ObserveWorkspace.jsx" <<'RS_EOF_FILE'
// dbplat-observe-workspace: one layout for both worlds.
//   LIVE -- the customer's databases, read only (green).
//   DEMO -- databases RunShore deployed itself (amber).
// Same menu and the same panels in both. Workload and Failover / PITR are DEMO only and
// shown locked in LIVE. In DEMO each menu item also shows its own actions (demoView), so
// there is no separate Environment screen: Databases deploys and destroys, Workload starts
// and stops load, Failover / PITR tests failover, recovery and replication, Assess runs the
// recovery assessment, Monitor deploys the observability tools.
import CustomerDatabasesPanel from "./CustomerDatabasesPanel";
import DiscoverPanel from "./DiscoverPanel";
import ActivityPanel from "./ActivityPanel";
import AssessPanel from "./AssessPanel";
import MonitorPanel from "./MonitorPanel";
import { DEMO_ONLY_VIEWS, OBSERVE_VIEWS } from "./observeMode";
import { CONTEXTS } from "./dbContext";

const MENU = {
  connect: { label: "Databases", live: "Add, test and register customer databases", demo: "Databases RunShore deployed" },
  discover: { label: "Discover", live: "What the database holds", demo: "What the database holds" },
  activity: { label: "Activity", live: "What the application runs", demo: "What the application runs" },
  assess: { label: "Assess", live: "The assessment report", demo: "The assessment report" },
  monitor: { label: "Monitor", live: "Customer observability and dashboards", demo: "Observability across RunShore demo databases" },
  workload: { label: "Workload", live: "DEMO only", demo: "Generate load, then read the insights" },
  failover: { label: "Failover / PITR", live: "DEMO only", demo: "Failover, recovery and replication tests" },
};

export default function ObserveWorkspace({ styles, world, view, onViewChange, onWorldChange, demoView, onRegistrationAction, onToolAction, isToolRunning }) {
  const live = world !== "demo";
  const ctx = CONTEXTS[live ? "LIVE" : "DEMO"];
  const current = OBSERVE_VIEWS.includes(view) ? view : "connect";
  // DEMO actions for this menu item (from App), shown under the shared panel.
  // runshore-relocate-status-v1: computed below, after `shared` exists.
  const locked = live && DEMO_ONLY_VIEWS.includes(current);
  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};
  const btn = { height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A", background: "#272C36", color: "#E3E7EC", fontSize: "12px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)" };
  // runshore-registration-v1: the Registration panel needs the shared pipeline callback in every workspace.
  const shared = current === "connect" ? <CustomerDatabasesPanel styles={styles} onDemoRegistrationAction={onRegistrationAction} onToolAction={onToolAction} isToolRunning={isToolRunning} />
    : current === "discover" ? <DiscoverPanel styles={styles} />
    : current === "activity" ? <ActivityPanel styles={styles} />
    : current === "assess" ? <AssessPanel styles={styles} />
    : current === "monitor" ? <MonitorPanel styles={styles} />
    : null;
  // DEMO actions for this menu item (from App). App may place the shared panel itself
  // (DEMO Databases: three columns), returning { embedsShared: true, node }.
  const demoRaw = !live && demoView ? demoView(current, shared) : null;
  const embeds = Boolean(demoRaw && demoRaw.embedsShared);
  const demoExtra = embeds ? demoRaw.node : demoRaw;

  return (
    <div
      className={current === "activity" ? "runshore-activity-workspace" : undefined}
      style={{
        display: "flex", gap: "24px", alignItems: "stretch", width: "100%",
        flexWrap: "nowrap", padding: "0 11px", boxSizing: "border-box",
        minWidth: 0,
        ...(current === "activity" ? { height: "calc(100svh - 190px)", minHeight: "420px", overflow: "hidden" } : {}),
      }}
    >
      <nav aria-label={`${live ? "LIVE" : "DEMO"} menu`} style={{ flex: "0 0 220px", width: "220px", minWidth: "190px", maxWidth: "240px", display: "flex", flexDirection: "column", gap: "6px", minHeight: 0, overflowY: current === "activity" ? "auto" : "visible" }}>
        <div style={{ fontSize: "12px", letterSpacing: "0.08em", textTransform: "uppercase", color: ctx.fg, padding: "0 4px 4px" }}>
          {live ? "CUSTOMER" : "DEMO"}
        </div>
        {OBSERVE_VIEWS.map((id) => {
          const on = id === current;
          const lock = live && DEMO_ONLY_VIEWS.includes(id);
          return (
            <button
              key={id}
              type="button"
              aria-current={on ? "page" : undefined}
              onClick={() => onViewChange(id)}
              style={{
                textAlign: "left", padding: "9px 12px", borderRadius: "6px", cursor: "pointer",
                border: `1px solid ${on ? ctx.border : "#313742"}`,
                background: on ? ctx.bg : "#22252F",
                color: lock ? "#6B7280" : on ? ctx.fg : "#E3E7EC",
                fontFamily: "var(--font-sans)", fontSize: "12px",
              }}
            >
              <div style={{ fontWeight: 600, textTransform: "uppercase", letterSpacing: "0.06em" }}>{MENU[id].label}{lock ? " (locked)" : ""}</div>
              <div style={{ color: lock ? "#6B7280" : "#A4AAB3", marginTop: "2px" }}>{live ? MENU[id].live : MENU[id].demo}</div>
            </button>
          );
        })}
        <div style={{ marginTop: "8px", padding: "8px 10px", border: "1px solid #313742", borderRadius: "6px", color: "#A4AAB3", fontSize: "12px", lineHeight: 1.6 }}>
          {live
            ? "Customer-owned databases. RunShore does not deploy, load, fail over or destroy customer databases."
            : "RunShore demo environments. Every action is available here: deploy, workload, failover / PITR, assess, monitor."}
        </div>
      </nav>

      <div style={{ flex: "1 1 0", minWidth: 0, minHeight: 0, height: current === "activity" ? "100%" : "auto", overflow: current === "activity" ? "hidden" : "visible" }}>
        {locked ? (
          <section style={panel}>
            <div style={header}>
              <h3 style={title}>{MENU[current].label}</h3>
              <span style={{ color: "#A4AAB3", fontSize: "12px" }}>DEMO only</span>
            </div>
            <div style={{ padding: "14px 12px", color: "#C9CED5", fontSize: "12px", lineHeight: 1.8 }}>
              <p style={{ margin: "0 0 10px" }}>{MENU[current].label} changes databases, so it is only available for RunShore's own demo databases.</p>
              <button type="button" style={btn} onClick={() => onWorldChange && onWorldChange("build", current)}>Open in DEMO</button>
            </div>
          </section>
        ) : (
          <div style={{ display: "flex", flexDirection: "column", gap: "16px", minWidth: 0, minHeight: 0, height: current === "activity" ? "100%" : "auto", overflow: current === "activity" ? "hidden" : "visible" }}>
            {embeds ? null : shared}
            {demoExtra}
          </div>
        )}
      </div>
    </div>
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
read -r -p "Apply the DEMO Databases three-column layout (Platform Status on the right)? (Type y and Enter. Do not paste other commands while this waits.) " ans
[ "$ans" = "y" ] || { echo "Cancelled. Nothing changed."; exit 0; }

step "3. Backup"
run mkdir -p "$BACKUP/src"
for e in "${FILES[@]}"; do
  IFS='|' read -r p b a <<<"$e"
  [ "$b" = "-" ] && continue
  run mkdir -p "$BACKUP/src/$(dirname "$p")"
  run cp -p "$SRC/$p" "$BACKUP/src/$p"
done
{ echo "Created: $(date '+%Y-%m-%d %H:%M:%S %z')"; echo "Script: runshore-v2-relocate-status-v1.sh"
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
echo "  http://127.0.0.1:5173/?mode=demo&view=connect   Platform Status on the right; Activity directly under the table"
echo
echo "Rollback:"
echo "  cp -Rp \"$BACKUP/src/\" \"$SRC/\""
echo
echo "RESULT: layout applied, build OK. Nothing committed."
