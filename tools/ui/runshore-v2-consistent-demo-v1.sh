#!/usr/bin/env bash
# =============================================================================
# runshore-v2-consistent-demo-v1.sh
# RUN ON: Mac (any Terminal). Frontend-only change to ~/runshore-v2.
#
# What it does (frontend only) -- one consistent DEMO screen
#   Every DEMO page has the same three columns, so nothing moves between pages:
#     Left:   Deployments -- Database (Deploy/Destroy) AND Observability tool,
#             always; then this page's own actions (no second database drop-down)
#     Centre: the page, then the Activity / Containers / Apps ... tabs
#     Right:  Platform Status
#   Changing page opens the tabs on Activity.
#   One button scheme everywhere (the V1 one): start-type = green,
#   stop-type = red, neutral = grey. Blue action buttons become green;
#   Remove / Stop tool / Yes, stop become red.
#   CUSTOMER keeps its layout (only the button colours change).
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
BACKUP="$REPO/logs/backups/consistent-demo-$TS"
LOGDIR="$REPO/logs/ui-changes"; LOG="$LOGDIR/consistent-demo-$TS.log"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rs-consist.XXXXXX")"
APPLIED=0
mkdir -p "$LOGDIR"
exec > >(tee "$LOG") 2>&1

# path | expected sha256 before | sha256 after (new)  ("-" = file is new)
FILES=(
  "App.jsx|455614a2a2a3f34af04b43ba38e4b6be7836fd5d465e914d51e8fa775f704463|1c81840a5c4bde0e8246404f373f8e075b19ef46d74d36583672537d3c53f21c"
  "components/observe/ObserveWorkspace.jsx|b2cdcdf4843e54691c1666179c3fdf6abe7027c3bc881658254f7f80c9936fa7|4de4354e9f4a2b812a02e1d87e4415dab5439c310b5b43f88a917365a5d265b7"
  "components/DatabaseOperationsPanel.jsx|397e3c26d5b5d9d6b56545b183ddc1ec6bc12eb4b09c0e47c45769a7eee3a287|464a6c551c0bf6e9b072545c378a8100a376f795f2e7accf5949ece08e936ede"
  "components/observe/AssessPanel.jsx|53f71c4a71e9c55f02336397edfb4bc12499678267c43966c467815e417028b8|a61b70db1a3198b0ec2cceb8426b023789ace4f3818cab3533d5c25ee0cd2ab5"
  "components/observe/DiscoverPanel.jsx|21e634b46af4eba79b4e831107500d5ff82bf7b1dcad5b8772ee78c38bf51245|6e287272904f45b84d36f023f639fdb8a194786a5948781e359d6f6696f4cfbd"
  "components/observe/MonitorPanel.jsx|9289af64b1c16da5b41ed20e34e4e461aa77fdf0ac6ace46e74834623d35b5ac|ea0284864d24fcef312e18f31bc190781640c7896c3a4904ee1ee83c8b3b3fa1"
  "components/observe/ActivityPanel.jsx|decc8d201078a24d19afb142a3bbe62af7befffe35375dfd448838bd7832ef6e|64dd9b167d186d67439302ecc3603eb38bc40e8c944d519dda4a6d19e1e356e7"
  "components/observe/CustomerDatabasesPanel.jsx|a86eb4fb197fd8176722fad8789c6d201c93eda6f9cb3c9164f62c0e2aa87896|769ffe36c22e4941de53f612740b7ed2182eb13b30b0bf5937b28391c2c0ee81"
  "components/shared/ObsRegistration.jsx|28faf5beaefd59002ee638707441858b4650cd775c7fe36f4d8b72c6e47c6464|8b8c65b74c4eec1a9b1802a5878c5cf3f59fad79dfa9feef7b18d09f5ec1b784"
  "components/inhouse/InhouseImportPanel.jsx|f5a9191f5baab9173ef2f65d49daeeaf56d18a5d2b0be5f37df076992849f337|160b58a6f650404a35ec3f140e2cdcf980bc5090ef33b1726fe224d3f41eb897"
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

  const [activeTab, setActiveTab] = useState("ACTIVITY");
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
        onViewChange={(v) => { setActiveTab("ACTIVITY"); setObserveView(v); }} // runshore-consistent-demo-v1: each page opens on Activity
        onWorldChange={setAppMode}
        onRegistrationAction={runDemoRegistrationAction} // runshore-registration-v1
        onToolAction={runObservabilityToolAction} // runshore-tool-guard-v1
        isToolRunning={targetIsDeployed}
        demoView={(view, sharedPanel) => {
          // runshore-consistent-demo-v1: every DEMO page has the same three columns, so nothing
          // moves between pages. Left: Deployments (the database AND the observability tool,
          // always), then this page's own actions. Centre: the page, then the Activity tabs.
          // Right: Platform Status.
          const pageOps = (DEMO_OPS_GROUPS[view] || []).filter((g) => g !== 'operation');
          return {
            embedsShared: true,
            node: (
              <div style={{ display: 'grid', gridTemplateColumns: 'minmax(240px, 280px) minmax(0, 1fr) minmax(210px, 250px)', gap: '16px', alignItems: 'start', minWidth: 0 }}>
                <div style={{ display: 'flex', flexDirection: 'column', gap: '16px', minWidth: 0 }}>
                  <section aria-label="Deployments" style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
                    <DatabaseOperationsPanel
                    groups={['operation']}
                    title="Database"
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
                  </section>
                  {pageOps.length > 0 && (
                    <DatabaseOperationsPanel
                    groups={pageOps}
                    showSelect={false}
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
                </div>
                <div style={{ display: 'flex', flexDirection: 'column', gap: '16px', minWidth: 0 }}>
                  {sharedPanel}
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
  // Activity fills the screen in CUSTOMER; inside the DEMO three-column layout it flows normally.
  const fullHeight = current === "activity" && !embeds;

  return (
    <div
      className={fullHeight ? "runshore-activity-workspace" : undefined}
      style={{
        display: "flex", gap: "24px", alignItems: "stretch", width: "100%",
        flexWrap: "nowrap", padding: "0 11px", boxSizing: "border-box",
        minWidth: 0,
        ...(fullHeight ? { height: "calc(100svh - 190px)", minHeight: "420px", overflow: "hidden" } : {}),
      }}
    >
      <nav aria-label={`${live ? "LIVE" : "DEMO"} menu`} style={{ flex: "0 0 220px", width: "220px", minWidth: "190px", maxWidth: "240px", display: "flex", flexDirection: "column", gap: "6px", minHeight: 0, overflowY: fullHeight ? "auto" : "visible" }}>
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

      <div style={{ flex: "1 1 0", minWidth: 0, minHeight: 0, height: fullHeight ? "100%" : "auto", overflow: fullHeight ? "hidden" : "visible" }}>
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
          <div style={{ display: "flex", flexDirection: "column", gap: "16px", minWidth: 0, minHeight: 0, height: fullHeight ? "100%" : "auto", overflow: fullHeight ? "hidden" : "visible" }}>
            {embeds ? null : shared}
            {demoExtra}
          </div>
        )}
      </div>
    </div>
  );
}
RS_EOF_FILE
  cat > "$WORK/new/DatabaseOperationsPanel.jsx" <<'RS_EOF_FILE'
import React, { useState } from "react";
import usePlatform from "../hooks/usePlatform";
import { inProgressLabel } from "./operationProgress"; // dbplat-in-progress-label
import { databaseRunsOn, LOCAL_ONLY_NOTE } from "../hooks/scopeSupport"; // dbplat-sybase-local-only
import DiagnosticsFindModal from "./DiagnosticsFindModal";
import { getDatabaseWorkloadStatus } from "../context/platformReducer";

// One text size for every control in this panel, taken from the shared scale
// in styles/tokens.css (--text-sm = 11px) so it matches Platform Status.
const PANEL_TEXT = "var(--text-sm, 12px)";

const DATABASE_OPTIONS = [
  "POSTGRESQL",
  "MONGODB",
  "MYSQL",
  "SYBASE",
];

const OPERATION_GROUPS = [
  {
    // One toggle button: green Deploy while the database is not deployed,
    // red Destroy while it is (see controlsFor in the component).
    key: "operation",
    label: "Operation",
    title: "Deploy or destroy the selected database",
    toggle: true,
    controls: [
      { label: "Deploy", action: "DEPLOY", tone: "start", title: "Deploy the database" },
      { label: "Destroy", action: "DESTROY", tone: "stop", title: "Destroy the deployed database" },
    ],
  },

  {
    // One toggle button: green Start while the workload is stopped, red Stop
    // while it is running (see controlsFor in the component).
    key: "workload",
    label: "Workload",
    title: "Start or stop the database workload",
    toggle: true,
    controls: [
      { label: "Start", action: "START WORKLOAD", tone: "start", title: "Start the workload" },
      { label: "Stop", action: "STOP WORKLOAD", tone: "stop", title: "Stop the running workload" },
    ],
  },
  {
    // Assessment runs to completion and is not user-cancellable.
    // Do not expose a STOP control unless a real cancellation capability exists.
    key: "assessment",
    label: "Assessment",
    title: "Run the database recovery and point-in-time assessment",
    controls: [{ label: "Start", action: "ASSESSMENT", tone: "start" }],
  },
  {
    // dbplat-insights: a read-only report of the last workload run -- throughput,
    // resilience under load (tests during the workload) and what each monitoring
    // tool saw. Allowed while a workload runs; saved under runtime/evidence/insights.
    key: "insights",
    label: "Insights",
    title: "Open the read-only workload insights report",
    controls: [
      {
        label: "Report",
        action: "INSIGHTS",
        tone: "start",
        title: "Insights: the last workload, resilience under load and what New Relic, PMM and Splunk saw (read-only, saved as evidence)",
      },
    ],
  },
  {
    // HA is built into every cluster (CNPG, PXC, PSMDB replica set); there is
    // nothing to start/stop. Failover TESTS it. Guarded to Kubernetes
    // scope + MySQL/PostgreSQL/MongoDB.
    key: "ha-test",
    label: "Failover",
    title: "Run a high-availability failover test",
    controls: [
      {
        label: "Failover",
        action: "FAILOVER",
        tone: "start",
        title: "Run an HA failover test (Kubernetes, AWS, Azure, GCP; MySQL, PostgreSQL, MongoDB)",
      },
    ],
  },
  {
    // Full-cluster-crash recovery (e.g. after minikube was shut down).
    // Kubernetes-family scopes, every database; guarded in useActionGuards.
    key: "recovery",
    label: "Recovery",
    title: "Recover the database after a crash",
    controls: [
      {
        label: "Recover",
        action: "RECOVER",
        tone: "start",
        title: "Recover the database after a crash -- does nothing if it is healthy (Kubernetes scopes)",
      },
    ],
  },
  {
    // Replication is a TEST (like HA TEST): proves writes on the primary
    // reach a replica, then leaves nothing running. Nothing to start/stop.
    key: "replication",
    label: "Replication",
    title: "Run a database replication test",
    supportedDatabases: ["MYSQL", "POSTGRESQL", "MONGODB"],
    controls: [
      {
        label: "Test",
        action: "DEPLOY REPLICA",
        tone: "start",
        supportedDatabases: ["MYSQL", "POSTGRESQL", "MONGODB"],
        title: "Run a replication test (Kubernetes, AWS, Azure, GCP; MySQL, PostgreSQL, MongoDB)",
      },
    ],
  },
];

const operationButtonStyle = (styles, tone, disabled, active) => ({
  ...styles.btnPrimary, flex:1, minHeight:"26px", padding:"4px 5px", margin:0,
  fontFamily:'var(--font-sans)', fontSize:PANEL_TEXT, fontWeight:400,
  lineHeight:"1.25", letterSpacing:"0.005em", textTransform:"none", whiteSpace:"nowrap", textAlign:"center",
  color:tone === "stop" ? "#F0B1B1" : "#FFFFFF",
  backgroundColor:tone === "stop" ? "#383C40" : "#246B52",
  border:tone === "stop" ? "1px solid #C66A6A" : "1px solid #347D63", borderRadius:"4px",
  ...(active ? {backgroundColor:tone === "stop" ? "#493237" : "#2B8061",color:"#FFFFFF",
    boxShadow:tone === "stop" ? "0 0 0 1px rgba(198,106,106,.28)" : "0 0 0 1px rgba(50,168,121,.28)",
    animation:"database-operation-pulse 1.2s ease-in-out infinite",cursor:"wait",opacity:1}
    : disabled ? styles.btnDisabled : {}),
});

if (
  typeof document !== "undefined" &&
  !document.getElementById("database-operation-pulse-style")
) {
  const style = document.createElement("style");
  style.id = "database-operation-pulse-style";
  style.textContent = `
    @keyframes database-operation-pulse {
      0%, 100% {
        transform: scale(1);
        filter: brightness(1);
      }
      50% {
        transform: scale(1.025);
        filter: brightness(1.12);
      }
    }
  `;
  document.head.appendChild(style);
}

export default function DatabaseOperationsPanel({
  styles,
  isDatabaseActionBlocked,
  handleDatabaseExecution,
  pipelineStatus,
  diagnosticsAvailable = false,
  diagnosticsOutput = "",
  selectedDBDeployed = false,
  // DEMO menu items show only their own groups, already open (e.g. Workload: ["workload", "insights"]).
  // Without groups the panel shows every group as an accordion (one open at a time).
  groups = null,
  title = "Database",
  // runshore-consistent-demo-v1: a page-actions panel acts on the database chosen in
  // Deployments, so it hides its own drop-down (one database drop-down per page).
  showSelect = true,
}) {
  const { state, dispatch } = usePlatform();

  const selectedDB = state.database.selected;
  const selectedLocalOnly = !databaseRunsOn(selectedDB, state.scope);
  // Same value App.jsx and Platform Status use, so a reload or a workload
  // started elsewhere shows the right colour.
  const workloadRunning =
    getDatabaseWorkloadStatus(state.workload, selectedDB) === "RUNNING";
  const [diagnosticsFindOpen, setDiagnosticsFindOpen] = useState(false);
  // Only one action group is expanded at a time; all groups start closed.
  const [openGroup, setOpenGroup] = useState(null);

  // Highlight only the button THIS panel clicked, and only while the
  // pipeline it started is running. pipelineStatus is global, so without
  // this an observability run would highlight the database's default action.
  const pipelineRunning =
    String(pipelineStatus || "").toUpperCase() === "RUNNING";
  const [clickedAction, setClickedAction] = useState(null);
  const [wasRunning, setWasRunning] = useState(pipelineRunning);
  if (wasRunning !== pipelineRunning) {
    setWasRunning(pipelineRunning);
    if (!pipelineRunning) {
      setClickedAction(null);
    }
  }

  const activeOperation =
    pipelineRunning && clickedAction
      ? String(clickedAction).toUpperCase()
      : "";

  const toggleOn = {
    operation: Boolean(selectedDBDeployed),
    workload: workloadRunning,
  };

  // Expanded toggle submenus display both actions, not just the current state.
  const controlsFor = (group) => group.controls;

  const visibleGroups = OPERATION_GROUPS.filter((group) => {
    if (groups && !groups.includes(group.key)) {
      return false;
    }

    if (group.supportedDatabases) {
      return group.supportedDatabases.includes(selectedDB);
    }

    if (group.mysqlOnly) {
      return selectedDB === "MYSQL";
    }

    return true;
  });

  return (
    <>
    <section
      style={{
        ...styles.panel,
        borderRadius: "5px",
        flex: "0 1 auto",
        minHeight: 0,
      }}
    >
      <header
        style={{
          ...styles.panelHeader,
        }}
      >
        <h2
          style={{
            ...styles.panelTitle,
            width: "100%",
            textAlign: "center",
          }}
        >
          {title}
        </h2>
      </header>

      <div
        style={{
          padding: "8px 8px 6px",
          display: "flex",
          flexDirection: "column",
          gap: "3px",
        }}
      >

        {showSelect && (
        <select
          id="database-select"
          aria-label="Database Platform"
          style={{
            ...styles.formSelect,
            padding: "4px 8px",
            minWidth: 0,
            width: "100%",
          }}
          value={selectedDB}
          onChange={(event) =>
            dispatch({
              type: "SET_DATABASE",
              database: {
                selected: event.target.value,
                action: "VALIDATE",
              },
            })
          }
        >
          <option value="NONE">-- Choose Database --</option>

          {DATABASE_OPTIONS.map((database) => {
            const runsHere = databaseRunsOn(database, state.scope);
            return (
              <option
                key={database}
                value={database}
                disabled={!runsHere}
                title={runsHere ? undefined : LOCAL_ONLY_NOTE}
              >
                {runsHere ? database : `${database} (on request)`}
              </option>
            );
          })}
        </select>
        )}

        {/* dbplat-diagnostics-find: FIND RESULTS removed - search is built into the diagnostics output */}

        {showSelect && selectedLocalOnly && (
          <div style={{ color: "#A4AAB3", fontSize: PANEL_TEXT, lineHeight: 1.4, padding: "2px 2px 0" }}>
            {LOCAL_ONLY_NOTE}
          </div>
        )}

        <div
          style={{
            height: "1px",
            backgroundColor: "#313742",
            margin: "1px 0",
          }}
        />

        {visibleGroups.map((group) => {
          const expanded = groups ? true : openGroup === group.key;
          const groupState = group.toggle ? toggleOn[group.key] : null;
          const progress = inProgressLabel(group, activeOperation);

          return (
            <div
              key={group.key}
              style={{
                border: "1px solid #343C48",
                borderRadius: "5px",
                background: expanded ? "#202631" : "#1C222C",
                overflow: "hidden",
              }}
            >
              <button
                type="button"
                aria-expanded={expanded}
                aria-controls={`database-actions-${group.key}`}
                title={group.title || `${group.label} actions`}
                onClick={() => { if (!groups) setOpenGroup(expanded ? null : group.key); }}
                style={{
                  display: "flex",
                  alignItems: "center",
                  justifyContent: "space-between",
                  width: "100%",
                  minHeight: "31px",
                  padding: "6px 9px",
                  border: 0,
                  background: expanded ? "#293342" : "transparent",
                  color: "#E3E7EC",
                  fontFamily: "var(--font-sans)",
                  fontSize: PANEL_TEXT,
                  fontWeight: 600,
                  letterSpacing: "0.055em",
                  textAlign: "left",
                  cursor: groups ? "default" : "pointer",
                }}
              >
                <span>{group.label}</span>
                <span style={{ display: "flex", alignItems: "center", gap: "7px" }}>
                  {groupState !== null && (
                    <span style={{
                      color: progress ? "#E0B26A" : (groupState ? "#82C9A8" : "#A4AAB3"),
                      fontSize: "12px",
                      fontWeight: 500,
                      letterSpacing: "0.02em",
                    }}>
                      {progress || (group.key === "operation"
                        ? (groupState ? "DEPLOYED" : "NOT DEPLOYED")
                        : (groupState ? "RUNNING" : "STOPPED"))}
                    </span>
                  )}
                  {!groups && (
                    <span aria-hidden="true" style={{ color: "#9AA5B3", fontSize: "12px" }}>
                      {expanded ? "−" : "+"}
                    </span>
                  )}
                </span>
              </button>

              {expanded && (
                <div
                  id={`database-actions-${group.key}`}
                  style={{
                    display: "grid",
                    gridTemplateColumns: "repeat(2, minmax(0, 1fr))",
                    gap: "6px",
                    padding: "7px",
                    borderTop: "1px solid #343C48",
                  }}
                >
                  {controlsFor(group).map((control) => {
                    const controlAction = String(control.action || "").toUpperCase();
                    const isActiveOperation =
                      Boolean(control.action) && activeOperation === controlAction;
                    const disabled =
                      group.pending ||
                      !control.action ||
                      (control.supportedDatabases &&
                        !control.supportedDatabases.includes(selectedDB)) ||
                      isDatabaseActionBlocked(control.action);

                    return (
                      <button
                        key={control.action || control.label}
                        type="button"
                        aria-label={`${group.label} ${control.label}`}
                        title={control.planned
                          ? "Planned — not implemented in backend"
                          : (control.title || `${control.label} — ${group.label}`)}
                        disabled={disabled}
                        onClick={() => {
                          setClickedAction(control.action);
                          dispatch({
                            type: "SET_DATABASE",
                            database: { action: control.action },
                          });
                          handleDatabaseExecution(control.action);
                        }}
                        style={{
                          ...operationButtonStyle(
                            styles,
                            control.tone,
                            disabled,
                            isActiveOperation
                          ),
                          width: "100%",
                          minWidth: 0,
                          minHeight: "30px",
                          padding: "6px 5px",
                          whiteSpace: "nowrap",
                          overflow: "hidden",
                          textOverflow: "ellipsis",
                        }}
                      >
                        {group.pending
                          ? "SOON"
                          : isActiveOperation
                            ? "\u00A0"
                            : control.label}
                      </button>
                    );
                  })}
                </div>
              )}
            </div>
          );
        })}
      </div>
    </section>

    {diagnosticsFindOpen && (
      <DiagnosticsFindModal
        output={diagnosticsOutput}
        database={selectedDB}
        scope={state.scope}
        onClose={() => setDiagnosticsFindOpen(false)}
      />
    )}
    </>
  );
}
RS_EOF_FILE
  cat > "$WORK/new/AssessPanel.jsx" <<'RS_EOF_FILE'
// dbplat-observe-assess: Customer Integration > Assess.
// Runs a fresh Discover and Activity reading (read-only) and builds the
// assessment: status, findings with evidence and labels, what could not be
// seen, and the queries RunShore ran. Downloadable as Markdown.
import { useCallback, useEffect, useState } from "react";
import { getCustomerDatabaseAssessment, listCustomerDatabases, runCustomerDatabaseAssessment } from "./observeApi";
import ContextBadge from "./ContextBadge";
import { dbOptionLabel } from "./dbContext";

const btn = { height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A", background: "#272C36", color: "#E3E7EC", fontSize: "12px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)" };
const btnMain = { ...btn, background: "#246B52", borderColor: "#347D63", color: "#FFFFFF" };
const mono = { fontFamily: "var(--font-mono, monospace)", wordBreak: "break-word" };
const card = { background: "#262B34", border: "1px solid #313742", borderRadius: "6px", padding: "10px 12px", minWidth: 0 };

const SEVERITY = {
  high: { bg: "#2D1517", fg: "#F28B82", border: "#6B2C2F", text: "High" },
  medium: { bg: "#2D2410", fg: "#E3B341", border: "#5C4813", text: "Medium" },
  low: { bg: "#1F2A3A", fg: "#79B8FF", border: "#2E4A66", text: "Low" },
  info: { bg: "#262B34", fg: "#A4AAB3", border: "#39404B", text: "Info" },
};
const STATUS = {
  red: { bg: "#2D1517", fg: "#F28B82", border: "#6B2C2F", text: "Red: action needed" },
  amber: { bg: "#2D2410", fg: "#E3B341", border: "#5C4813", text: "Amber: worth attention" },
  green: { bg: "#12261E", fg: "#56D364", border: "#1F5133", text: "Green: no significant findings" },
};
const FACT_LABELS = {
  version: "Version",
  uptime: "Up for",
  schemas: "Schemas",
  tables: "Tables",
  data_and_indexes_mb: "Data and indexes (MB)",
  buffer_pool_mb: "Buffer pool (MB)",
  statistics_since: "Statistics since",
};
const factLabel = (k) => FACT_LABELS[k] || k.replaceAll("_", " ");
const factEntries = (facts) => Object.keys(FACT_LABELS).filter((k) => facts && facts[k] !== undefined).map((k) => [k, facts[k]]);
const pill = (s) => ({ display: "inline-block", padding: "2px 8px", borderRadius: "10px", fontSize: "12px", background: s.bg, color: s.fg, border: `1px solid ${s.border}`, whiteSpace: "nowrap" });

function toMarkdown(a) {
  const lines = [];
  lines.push(`# Database assessment: ${a.customer} / ${a.name}`, "");
  lines.push(`Created ${a.created_at} by RunShore (read-only). Engine: ${a.engine}. Discovery ${a.discovery_at}; activity ${a.activity_at}.`, "");
  lines.push(`**Overall status: ${(STATUS[a.status] || {}).text || a.status}.** ${a.summary}`, "");
  if ((a.actions || []).length) {
    lines.push("## What to do first", "");
    a.actions.forEach((x, i) => lines.push(`${i + 1}. ${x}`));
    lines.push("");
  }
  lines.push("| Fact | Value |", "|---|---|");
  factEntries(a.facts).forEach(([k, v]) => lines.push(`| ${factLabel(k)} | ${v} |`));
  lines.push("", "## Findings", "");
  (a.findings || []).forEach((f, i) => {
    lines.push(`### ${i + 1}. ${f.title}`, "", `- Severity: ${f.severity}`, `- Basis: ${f.label}${f.reference ? ` + reference (${f.reference})` : ""}`, `- Evidence: ${f.evidence}`, `- Impact: ${f.impact}`, `- Action: ${f.action}`, "");
  });
  if ((a.passed || []).length) {
    lines.push("## Checked and fine", "");
    a.passed.forEach((p) => lines.push(`- **${p.title}**: ${p.evidence}`));
    lines.push("");
  }
  lines.push("## What could not be seen", "");
  (a.gaps || []).forEach((g) => lines.push(`- **${g.title}** (${g.label}): ${g.evidence} ${g.action}`));
  lines.push("", "## Read-only queries RunShore ran", "");
  (a.queries_run || []).forEach((q) => lines.push(`- \`${q}\``));
  lines.push("", "Labels: verified = read from the database's own catalogue or settings; observed = measured from activity; customer-supplied = must come from the customer; not verifiable = not visible over a database connection.", "");
  return lines.join("\n");
}

function download(a) {
  const blob = new Blob([toMarkdown(a)], { type: "text/markdown" });
  const url = URL.createObjectURL(blob);
  const link = document.createElement("a");
  link.href = url;
  link.download = `runshore-assessment-${a.name}-${String(a.created_at).slice(0, 10)}.md`;
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

function FindingRow({ f }) {
  const s = SEVERITY[f.severity] || SEVERITY.info;
  return (
    <div style={{ borderTop: "1px solid #313742", padding: "10px 12px", display: "grid", gridTemplateColumns: "minmax(0, 1fr)", gap: "4px", fontSize: "12px", lineHeight: 1.6 }}>
      <div style={{ display: "flex", gap: "8px", alignItems: "center", flexWrap: "wrap" }}>
        <span style={pill(s)}>{s.text}</span>
        <span style={{ ...pill(SEVERITY.info), color: "#C9CED5" }}>{f.label}</span>
        {f.reference && <span style={{ ...pill(SEVERITY.info), color: "#C9CED5" }}>+ reference</span>}
        <span style={{ color: "#F3F6FA", fontWeight: 600, fontSize: "13px" }}>{f.title}</span>
      </div>
      <div><span style={{ color: "#A4AAB3" }}>Evidence: </span><span style={mono}>{f.evidence}</span></div>
      <div><span style={{ color: "#A4AAB3" }}>Impact: </span>{f.impact}</div>
      <div><span style={{ color: "#A4AAB3" }}>Action: </span>{f.action}</div>
      {f.reference && <div><span style={{ color: "#A4AAB3" }}>Reference: </span>{f.reference}</div>}
    </div>
  );
}

export default function AssessPanel({ styles }) {
  const [databases, setDatabases] = useState([]);
  const [selected, setSelected] = useState("");
  const [report, setReport] = useState(null);
  const [checks, setChecks] = useState([]);
  const [message, setMessage] = useState("");
  const [notice, setNotice] = useState(false); // a 409 answer is a notice ("not available yet"), not an error
  const [busy, setBusy] = useState(false);

  const loadSaved = useCallback(async (name) => {
    setReport(null);
    setChecks([]);
    setMessage(""); setNotice(false);
    if (!name) return;
    try {
      const data = await getCustomerDatabaseAssessment(name);
      setReport(data.assessment || null);
    } catch (error) {
      if (error.status !== 404) { setMessage(error.message); setNotice(error.status === 409); }
    }
  }, []);

  useEffect(() => {
    const timer = setTimeout(async () => {
      try {
        const data = await listCustomerDatabases();
        const items = Array.isArray(data.databases) ? data.databases : [];
        setDatabases(items);
        if (items.length) {
          setSelected(items[0].name);
          loadSaved(items[0].name);
        }
      } catch (error) {
        setMessage(error.message); setNotice(error.status === 409);
      }
    }, 0);
    return () => clearTimeout(timer);
  }, [loadSaved]);

  const run = async () => {
    if (!selected) return;
    setBusy(true);
    setMessage(""); setNotice(false);
    setChecks([]);
    try {
      const data = await runCustomerDatabaseAssessment(selected);
      setReport(data.assessment || null);
      setChecks(data.checks || []);
    } catch (error) {
      setMessage(error.message); setNotice(error.status === 409);
      setChecks(error.checks || []);
    } finally {
      setBusy(false);
    }
  };

  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};
  const st = report ? STATUS[report.status] || STATUS.amber : null;

  return (
    <div style={{ display: "flex", flexDirection: "column", gap: "16px" }}>
      <section style={{ ...panel, padding: "12px", flexDirection: "row", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
        <label style={{ display: "flex", alignItems: "center", gap: "8px", fontSize: "12px", color: "#A4AAB3" }}>
          Database
          <select style={{ ...(styles?.formSelect || {}), width: "260px" }} value={selected} onChange={(e) => { setSelected(e.target.value); loadSaved(e.target.value); }}>
            {databases.length === 0 && <option value="">None yet: add one under Connect</option>}
            {databases.map((d) => <option key={d.name} value={d.name}>{dbOptionLabel(d)}</option>)}
          </select>
        </label>
        <ContextBadge db={databases.find((d) => d.name === selected)} />
        <button type="button" style={btnMain} disabled={busy || !selected} onClick={run}>{busy ? "Assessing (about 15 s)..." : "Run assessment"}</button>
        {report && <button type="button" style={btn} onClick={() => download(report)}>Download report (Markdown)</button>}
        <span style={{ color: "#A4AAB3", fontSize: "12px" }}>{report ? `Created ${report.created_at}` : "Runs a fresh Discover and Activity reading, then builds the report. Read-only."}</span>
      </section>

      {(message || checks.length > 0) && (
        <section style={{ ...panel, padding: "10px 12px", ...mono, fontSize: "12px", lineHeight: 1.9 }}>
          {checks.map((line, i) => (
            <div key={i}><span style={{ color: line.status === "PASS" ? "#56D364" : line.status === "WARN" ? "#E3B341" : "#F28B82" }}>{line.status}</span>{"  "}{line.text}</div>
          ))}
          {message && <div style={{ color: notice ? "#C9CED5" : "#F28B82", fontFamily: "var(--font-sans)" }}>{message}</div>}
        </section>
      )}

      {report && (
        <>
          <section style={{ ...card, background: st.bg, borderColor: st.border, display: "flex", gap: "14px", alignItems: "center", flexWrap: "wrap" }}>
            <span style={{ fontSize: "17px", fontWeight: 600, color: st.fg }}>{st.text}</span>
            <span style={{ color: "#C9CED5", fontSize: "13px" }}>{report.summary}</span>
          </section>
          {(report.actions || []).length > 0 && (
            <section style={panel}>
              <div style={header}><h3 style={title}>What to do first</h3><span style={{ color: "#A4AAB3", fontSize: "12px" }}>From the high and medium findings, then the gaps</span></div>
              <ol style={{ margin: 0, padding: "10px 12px 12px 32px", fontSize: "13px", lineHeight: 1.8, color: "#E3E7EC" }}>
                {report.actions.map((x) => <li key={x}>{x}</li>)}
              </ol>
            </section>
          )}
          <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(150px, 1fr))", gap: "12px" }}>
            {factEntries(report.facts).map(([k, v]) => (
              <div key={k} style={card}>
                <div style={{ fontSize: "12px", color: "#A4AAB3" }}>{factLabel(k)}</div>
                <div style={{ fontSize: "15px", fontWeight: 500, marginTop: "4px", color: "#F3F6FA", wordBreak: "break-word" }}>{v || "-"}</div>
              </div>
            ))}
          </div>
          <section style={panel}>
            <div style={header}><h3 style={title}>Findings</h3><span style={{ color: "#A4AAB3", fontSize: "12px" }}>Highest severity first</span></div>
            {(report.findings || []).length === 0 && <div style={{ padding: "12px", color: "#A4AAB3", fontSize: "12px" }}>No findings.</div>}
            {(report.findings || []).map((f) => <FindingRow key={f.id} f={f} />)}
          </section>
          {(report.passed || []).length > 0 && (
            <section style={panel}>
              <div style={header}><h3 style={title}>Checked and fine</h3><span style={{ color: "#A4AAB3", fontSize: "12px" }}>{report.passed.length} checks with nothing to report</span></div>
              <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "12px" }}>
                <tbody>
                  {report.passed.map((p) => (
                    <tr key={p.id}>
                      <td style={{ padding: "7px 12px", borderTop: "1px solid #313742", color: "#56D364", width: "34%" }}>{p.title}</td>
                      <td style={{ padding: "7px 12px", borderTop: "1px solid #313742", color: "#C9CED5", ...mono }}>{p.evidence}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </section>
          )}
          <section style={panel}>
            <div style={header}><h3 style={title}>What could not be seen</h3><span style={{ color: "#A4AAB3", fontSize: "12px" }}>Gaps the customer can close</span></div>
            {(report.gaps || []).map((f) => <FindingRow key={f.id} f={f} />)}
          </section>
          <section style={panel}>
            <div style={header}><h3 style={title}>Read-only queries RunShore ran</h3></div>
            <ul style={{ margin: 0, padding: "10px 12px 12px 30px", fontSize: "12px", lineHeight: 1.8, color: "#C9CED5" }}>
              {(report.queries_run || []).map((q) => <li key={q} style={mono}>{q}</li>)}
            </ul>
            <div style={{ padding: "0 12px 12px", color: "#A4AAB3", fontSize: "12px" }}>
              Labels: verified = read from the database&apos;s own catalogue or settings; observed = measured from activity; customer-supplied = must come from the customer; not verifiable = not visible over a database connection.
            </div>
          </section>
        </>
      )}
    </div>
  );
}
RS_EOF_FILE
  cat > "$WORK/new/DiscoverPanel.jsx" <<'RS_EOF_FILE'
// dbplat-observe-discover: Customer Integration > Discover.
// A read-only inventory of a customer database, read from its system catalogues:
// server settings, schemas, largest tables, tables without a primary key, and
// accounts (user@host only). Nothing in the customer database is changed.
import { useCallback, useEffect, useState } from "react";
import { discoverCustomerDatabase, getCustomerDatabaseDiscovery, listCustomerDatabases } from "./observeApi";
import { dbOptionLabel } from "./dbContext";

const btn = {
  height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A",
  background: "#272C36", color: "#E3E7EC", fontSize: "12px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)",
};
const btnMain = { ...btn, background: "#246B52", borderColor: "#347D63", color: "#FFFFFF" };
const cell = { padding: "7px 12px", borderTop: "1px solid #313742" };
const head = { padding: "7px 12px", fontWeight: 500, color: "#A4AAB3", textAlign: "left" };
const num = { ...cell, textAlign: "right", fontVariantNumeric: "tabular-nums" };
const card = { background: "#262B34", border: "1px solid #313742", borderRadius: "6px", padding: "10px 12px", minWidth: 0 };

const fmtMb = (v) => (v === null || v === undefined ? "-" : `${Number(v).toLocaleString(undefined, { maximumFractionDigits: 2 })} MB`);
const fmtInt = (v) => (v === null || v === undefined ? "-" : Math.round(Number(v)).toLocaleString());
const fmtUptime = (s) => {
  const sec = Math.round(Number(s) || 0);
  const d = Math.floor(sec / 86400), h = Math.floor((sec % 86400) / 3600), m = Math.floor((sec % 3600) / 60);
  return d ? `${d} d ${h} h` : h ? `${h} h ${m} min` : `${m} min`;
};
const onOff = (v) => (String(v) === "1" ? "ON" : String(v) === "0" ? "OFF" : String(v));

function Section({ styles, title, note, children }) {
  return (
    <section style={styles?.panel || {}}>
      <div style={styles?.panelHeader || {}}>
        <h3 style={styles?.panelTitle || {}}>{title}</h3>
        {note && <span style={{ color: "#A4AAB3", fontSize: "12px" }}>{note}</span>}
      </div>
      <div style={{ overflowX: "auto" }}>{children}</div>
    </section>
  );
}

export default function DiscoverPanel({ styles }) {
  const [databases, setDatabases] = useState([]);
  const [selected, setSelected] = useState("");
  const [discovery, setDiscovery] = useState(null);
  const [message, setMessage] = useState("");
  const [notice, setNotice] = useState(false); // a 409 answer is a notice ("not available yet"), not an error
  const [checks, setChecks] = useState([]);
  const [busy, setBusy] = useState(false);

  const loadSaved = useCallback(async (name) => {
    setDiscovery(null);
    setChecks([]);
    setMessage(""); setNotice(false);
    if (!name) return;
    try {
      const data = await getCustomerDatabaseDiscovery(name);
      setDiscovery(data.discovery || null);
    } catch (error) {
      if (error.status !== 404) { setMessage(error.message); setNotice(error.status === 409); } // 404 here just means "not read yet"
    }
  }, []);

  useEffect(() => {
    const timer = setTimeout(async () => {
      try {
        const data = await listCustomerDatabases();
        const list = Array.isArray(data.databases) ? data.databases : [];
        setDatabases(list);
        if (list.length) {
          setSelected(list[0].name);
          loadSaved(list[0].name);
        }
      } catch (error) {
        setMessage(error.message); setNotice(error.status === 409);
      }
    }, 0);
    return () => clearTimeout(timer);
  }, [loadSaved]);

  const run = async () => {
    if (!selected) return;
    setBusy(true);
    setMessage(""); setNotice(false);
    setChecks([]);
    try {
      const data = await discoverCustomerDatabase(selected);
      setDiscovery(data.discovery || null);
      setChecks(data.checks || []);
    } catch (error) {
      setMessage(error.message); setNotice(error.status === 409);
      setChecks(error.checks || []);
    } finally {
      setBusy(false);
    }
  };

  const inv = discovery?.inventory || {};
  const server = inv.server || {};
  const settings = server.settings || {};
  const schemas = [...(inv.schemas || [])].sort((a, b) => (b.data_mb + b.index_mb) - (a.data_mb + a.index_mb));
  const tables = [...(inv.largest_tables || [])].sort((a, b) => (b.data_mb + b.index_mb) - (a.data_mb + a.index_mb));
  const noPk = inv.tables_without_primary_key || [];
  const accounts = Array.isArray(discovery?.accounts) ? discovery.accounts : null;
  const totalMb = schemas.reduce((sum, s) => sum + Number(s.data_mb || 0) + Number(s.index_mb || 0), 0);
  const totalTables = schemas.reduce((sum, s) => sum + Number(s.tables || 0), 0);

  return (
    <div style={{ display: "flex", flexDirection: "column", gap: "16px" }}>
      <section style={{ ...(styles?.panel || {}), padding: "12px", flexDirection: "row", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
        <label style={{ display: "flex", alignItems: "center", gap: "8px", fontSize: "12px", color: "#A4AAB3" }}>
          Database
          <select style={{ ...(styles?.formSelect || {}), width: "260px" }} value={selected}
            onChange={(e) => { setSelected(e.target.value); loadSaved(e.target.value); }}>
            {databases.length === 0 && <option value="">None yet: add one under Connect</option>}
            {databases.map((d) => <option key={d.name} value={d.name}>{dbOptionLabel(d)}</option>)}
          </select>
        </label>
        <button type="button" style={btnMain} disabled={busy || !selected} onClick={run}>{busy ? "Reading..." : "Run discovery"}</button>
        <span style={{ color: "#A4AAB3", fontSize: "12px" }}>
          {discovery ? `Last read ${inv.collected_at || ""} as ${inv.collected_as || ""}` : "Read-only: system catalogues only. Nothing is changed."}
        </span>
      </section>

      {(message || checks.length > 0) && (
        <section style={{ ...(styles?.panel || {}), padding: "10px 12px", fontFamily: "var(--font-mono, monospace)", fontSize: "12px", lineHeight: 1.9 }}>
          {checks.map((line, i) => (
            <div key={i}>
              <span style={{ color: line.status === "PASS" ? "#56D364" : line.status === "WARN" ? "#E3B341" : "#F28B82" }}>{line.status}</span>{"  "}{line.text}
            </div>
          ))}
          {message && <div style={{ color: notice ? "#C9CED5" : "#F28B82", fontFamily: "var(--font-sans)" }}>{message}</div>}
        </section>
      )}

      {discovery && (
        <>
          <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(150px, 1fr))", gap: "12px" }}>
            {[
              ["Version", server.version],
              ["Uptime", fmtUptime(server.uptime_s)],
              ["Data and indexes", fmtMb(totalMb)],
              ["Schemas", fmtInt(schemas.length)],
              ["Tables", fmtInt(totalTables)],
              ["Without primary key", fmtInt(noPk.length)],
            ].map(([label, value]) => (
              <div key={label} style={card}>
                <div style={{ fontSize: "12px", color: "#A4AAB3" }}>{label}</div>
                <div style={{ fontSize: "18px", fontWeight: 500, marginTop: "4px", color: label === "Without primary key" && noPk.length ? "#E3B341" : "#F3F6FA", wordBreak: "break-word" }}>{value}</div>
              </div>
            ))}
          </div>

          <Section styles={styles} title="Schemas" note="Application schemas (system schemas left out)">
            <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "12px" }}>
              <thead><tr><th style={head}>Schema</th><th style={{ ...head, textAlign: "right" }}>Tables</th><th style={{ ...head, textAlign: "right" }}>Rows (estimate)</th><th style={{ ...head, textAlign: "right" }}>Data</th><th style={{ ...head, textAlign: "right" }}>Indexes</th></tr></thead>
              <tbody>
                {schemas.map((s) => (
                  <tr key={s.schema}><td style={cell}>{s.schema}</td><td style={num}>{fmtInt(s.tables)}</td><td style={num}>{fmtInt(s.rows_est)}</td><td style={num}>{fmtMb(s.data_mb)}</td><td style={num}>{fmtMb(s.index_mb)}</td></tr>
                ))}
              </tbody>
            </table>
          </Section>

          <Section styles={styles} title="Largest tables" note={`Top ${tables.length} by size`}>
            <table style={{ width: "100%", minWidth: "760px", borderCollapse: "collapse", fontSize: "12px" }}>
              <thead><tr><th style={head}>Table</th><th style={head}>Engine</th><th style={{ ...head, textAlign: "right" }}>Rows (estimate)</th><th style={{ ...head, textAlign: "right" }}>Data</th><th style={{ ...head, textAlign: "right" }}>Indexes</th><th style={{ ...head, textAlign: "right" }}>Index count</th><th style={head}>Primary key</th></tr></thead>
              <tbody>
                {tables.map((t) => (
                  <tr key={`${t.schema}.${t.table}`}>
                    <td style={{ ...cell, fontFamily: "var(--font-mono, monospace)" }}>{t.schema}.{t.table}</td>
                    <td style={cell}>{t.engine}</td><td style={num}>{fmtInt(t.rows_est)}</td><td style={num}>{fmtMb(t.data_mb)}</td><td style={num}>{fmtMb(t.index_mb)}</td><td style={num}>{fmtInt(t.indexes)}</td>
                    <td style={{ ...cell, color: Number(t.primary_key) === 1 ? "#56D364" : "#E3B341" }}>{Number(t.primary_key) === 1 ? "Yes" : "No"}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </Section>

          {noPk.length > 0 && (
            <Section styles={styles} title="Tables without a primary key" note="Finding: slows replication and some queries; worth a key">
              <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "12px" }}>
                <thead><tr><th style={head}>Table</th><th style={{ ...head, textAlign: "right" }}>Rows (estimate)</th></tr></thead>
                <tbody>
                  {noPk.map((t) => <tr key={`${t.schema}.${t.table}`}><td style={{ ...cell, fontFamily: "var(--font-mono, monospace)" }}>{t.schema}.{t.table}</td><td style={num}>{fmtInt(t.rows_est)}</td></tr>)}
                </tbody>
              </table>
            </Section>
          )}

          <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(340px, 1fr))", gap: "16px" }}>
            <Section styles={styles} title="Settings">
              <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "12px" }}>
                <tbody>
                  {(inv.engine === "postgresql"
                    ? [["Database", inv.database || "-"], ["Connections now", fmtInt(server.threads_connected)], ["Read-only standby", server.in_recovery ? "yes" : "no"],
                       ...Object.entries(settings).sort(([a], [b]) => a.localeCompare(b)).map(([k, v]) => [k, String(v ?? "-")])]
                    : [
                    ["Buffer pool", `${fmtInt(settings.innodb_buffer_pool_size_mb)} MB`],
                    ["Max connections", fmtInt(settings.max_connections)],
                    ["Connections now", fmtInt(server.threads_connected)],
                    ["Character set", `${settings.character_set_server || "-"} / ${settings.collation_server || "-"}`],
                    ["performance_schema", onOff(settings.performance_schema)],
                    ["Slow query log", `${onOff(settings.slow_query_log)} (over ${settings.long_query_time ?? "-"} s)`],
                    ["Binary log", `${onOff(settings.log_bin)} (${settings.binlog_format || "-"})`],
                    ["innodb_flush_log_at_trx_commit", String(settings.innodb_flush_log_at_trx_commit ?? "-")],
                    ["Time zone", settings.time_zone || "-"],
                    ["SQL mode", settings.sql_mode || "-"],
                  ]).map(([k, v]) => (
                    <tr key={k}><td style={{ ...cell, color: "#A4AAB3", width: "45%" }}>{k}</td><td style={{ ...cell, wordBreak: "break-word" }}>{v}</td></tr>
                  ))}
                </tbody>
              </table>
            </Section>
            <Section styles={styles} title="Accounts" note="user@host only, never passwords">
              {accounts === null ? (
                <div style={{ padding: "12px", color: "#A4AAB3", fontSize: "12px", lineHeight: 1.6 }}>Not listed: the monitoring account cannot read mysql.user. This is optional.</div>
              ) : (
                <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "12px" }}>
                  <tbody>
                    {accounts.map((a) => (
                      <tr key={`${a.user}@${a.host}`}>
                        <td style={{ ...cell, fontFamily: "var(--font-mono, monospace)" }}>{a.user}@{a.host}</td>
                        <td style={{ ...cell, color: "#A4AAB3" }}>{a.user.startsWith("mysql.") || a.user === "debian-sys-maint" ? "system" : ""}{a.locked === "Y" ? " locked" : ""}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              )}
            </Section>
          </div>
        </>
      )}
    </div>
  );
}
RS_EOF_FILE
  cat > "$WORK/new/MonitorPanel.jsx" <<'RS_EOF_FILE'
// dbplat-observe-monitor: Customer Integration > Monitor.
// What PMM knows about a customer database: registration, collector agents,
// whether the database is up and when PMM last collected from it, plus links
// to the PMM dashboards filtered to this database and customer.
import { useCallback, useEffect, useState } from "react";
import { checkCustomerDatabaseMonitoring, listCustomerDatabases, openPMM } from "./observeApi";
import ContextBadge from "./ContextBadge";
import { dbOptionLabel } from "./dbContext";

const btn = { height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A", background: "#272C36", color: "#E3E7EC", fontSize: "12px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)" };
const btnMain = { ...btn, background: "#246B52", borderColor: "#347D63", color: "#FFFFFF" };
const card = { background: "#262B34", border: "1px solid #313742", borderRadius: "6px", padding: "10px 12px", minWidth: 0 };
const mono = { fontFamily: "var(--font-mono, monospace)" };

// Times come from PMM's own clock: the sample age is worked out by PMM, so a
// browser or VM clock difference cannot distort it, and it does not keep
// growing while the page stays open.
const clock = (epochSeconds) => (epochSeconds ? new Date(Number(epochSeconds) * 1000).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" }) : "-");
function sampleAge(state) {
  if (state?.sample_age_s === null || state?.sample_age_s === undefined) return "-";
  const s = Math.max(0, Number(state.sample_age_s));
  if (s < 90) return `${s} s before the check`;
  if (s < 5400) return `${Math.round(s / 60)} min before the check`;
  return `${Math.round(s / 3600)} h before the check`;
}

// Collector status words and colours (one line per observability tool, from the backend).
const COLLECTOR_STATUS = {
  registered: ["Registered", "#56D364"],
  not_registered: ["Not registered", "#F28B82"],
  unknown: ["-", "#A4AAB3"],
  not_connected: ["Not connected", "#A4AAB3"],
  not_supported: ["Not supported", "#6B7280"],
};

// Monitor (LIVE and DEMO): for the chosen database, the monitoring check (registered or not, the
// tiles), the Collector table (one row per observability tool: PMM, New Relic, Splunk, ... with its
// collectors) and the PMM dashboard and Query Analytics links. The check runs when the screen opens.
export default function MonitorPanel({ styles }) {
  const [databases, setDatabases] = useState([]);
  const [selected, setSelected] = useState("__all__");
  const [state, setState] = useState(null);
  const [collectors, setCollectors] = useState([]);
  const [checks, setChecks] = useState([]);
  const [message, setMessage] = useState("");
  const [notice, setNotice] = useState(false); // a 409 answer is a notice ("not available yet"), not an error
  const [busy, setBusy] = useState(false);
  const [allResults, setAllResults] = useState([]);

  const check = useCallback(async (name) => {
    if (!name) return;
    setBusy(true);
    setMessage(""); setNotice(false);
    setChecks([]);
    try {
      const data = await checkCustomerDatabaseMonitoring(name);
      setState(data.monitor || null);
      setCollectors(Array.isArray(data.collectors) ? data.collectors : []);
      setChecks(data.checks || []);
    } catch (error) {
      setState(error.monitor || null);
      setCollectors(Array.isArray(error.collectors) ? error.collectors : []);
      setMessage(error.message); setNotice(error.status === 409);
      setChecks(error.checks || []);
    } finally {
      setBusy(false);
    }
  }, []);

  const checkAll = useCallback(async (items) => {
    const targets = Array.isArray(items) ? items : [];
    setState(null);
    setCollectors([]);
    setChecks([]);
    setMessage("");
    setNotice(false);
    setBusy(true);
    if (targets.length === 0) {
      setAllResults([]);
      setBusy(false);
      return;
    }

    const results = new Array(targets.length);
    let cursor = 0;
    const worker = async () => {
      while (cursor < targets.length) {
        const index = cursor++;
        const target = targets[index];
        try {
          const data = await checkCustomerDatabaseMonitoring(target.name);
          results[index] = {
            name: target.name,
            monitor: data.monitor || null,
            collectors: Array.isArray(data.collectors) ? data.collectors : [],
            checks: Array.isArray(data.checks) ? data.checks : [],
            message: "",
            notice: false,
          };
        } catch (error) {
          results[index] = {
            name: target.name,
            monitor: error.monitor || null,
            collectors: Array.isArray(error.collectors) ? error.collectors : [],
            checks: Array.isArray(error.checks) ? error.checks : [],
            message: error.message || "Monitoring check failed.",
            notice: error.status === 409,
          };
        }
      }
    };
    try {
      await Promise.all(Array.from(
        { length: Math.min(4, targets.length) },
        () => worker(),
      ));
      setAllResults(results);
    } finally {
      setBusy(false);
    }
  }, []);

  useEffect(() => {
    const timer = setTimeout(async () => {
      try {
        const data = await listCustomerDatabases();
        const items = Array.isArray(data.databases) ? data.databases : [];
        setDatabases(items);
        if (items.length) {
          setSelected("__all__");
          checkAll(items);
        } else {
          setSelected("");
          setAllResults([]);
        }
      } catch (error) {
        setMessage(error.message); setNotice(error.status === 409);
      }
    }, 0);
    return () => clearTimeout(timer);
  }, [checkAll]);

  const db = databases.find((d) => d.name === selected);
  const open = async (path) => {
    try {
      await openPMM(path);
    } catch (error) {
      setMessage(error.message); setNotice(error.status === 409);
    }
  };
  const svc = encodeURIComponent(selected);
  // PMM's instance summary dashboard for this database's engine.
  const dash = db?.engine === "postgresql" ? { uid: "postgresql-instance-summary", label: "PostgreSQL" } : { uid: "mysql-instance-summary", label: "MySQL" };
  const cust = encodeURIComponent(db?.customer || "");
  const agents = state?.agents || [];
  const running = agents.filter((a) => a.status === "Running").length;
  const panel = styles?.panel || {};

  return (
    <div style={{ display: "flex", flexDirection: "column", gap: "16px" }}>
      <section style={{ ...panel, padding: "12px", flexDirection: "row", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
        <label style={{ display: "flex", alignItems: "center", gap: "8px", fontSize: "12px", color: "#A4AAB3" }}>
          Database
          <select
            style={{ ...(styles?.formSelect || {}), width: "260px" }}
            value={selected}
            onChange={(e) => {
              const value = e.target.value;
              setSelected(value);
              setState(null); setCollectors([]); setChecks([]); setMessage("");
              if (value === "__all__") checkAll(databases);
              else { setAllResults([]); check(value); }
            }}
          >
            {databases.length === 0 && <option value="">None yet: add one under Databases</option>}
            {databases.length > 0 && <option value="__all__">All databases ({databases.length})</option>}
            {databases.map((d) => <option key={d.name} value={d.name}>{dbOptionLabel(d)}</option>)}
          </select>
        </label>
        {selected !== "__all__" && <ContextBadge db={databases.find((d) => d.name === selected)} />}
        <button
          type="button"
          style={btnMain}
          disabled={busy || (selected === "__all__" ? databases.length === 0 : !selected)}
          onClick={() => selected === "__all__" ? checkAll(databases) : check(selected)}
        >
          {busy ? "Checking..." : selected === "__all__" ? "Check all databases" : "Check monitoring"}
        </button>
        {selected !== "__all__" && <>
          <button type="button" style={btn} disabled={!selected} onClick={() => open(`/graph/d/${dash.uid}/${dash.uid}?var-service_name=${svc}`)}>Open {dash.label} dashboard</button>
          <button type="button" style={btn} disabled={!selected} onClick={() => open(`/pmm-ui/graph/d/pmm-qan/pmm-query-analytics?var-environment=${db?.owner === "runshore" ? "demo" : "customer"}&var-service_name=${svc}&var-customer=${cust}`)}>Open Query Analytics</button>
        </>}
        <span style={{ color: "#A4AAB3", fontSize: "12px" }}>Asks the monitoring tools only. The database is not touched.</span>
      </section>

      {selected === "__all__" && message && (
        <section style={{ ...panel, padding: "10px 12px", color: notice ? "#C9CED5" : "#F28B82", fontSize: "12px" }}>
          {message}
        </section>
      )}

      {selected === "__all__" && databases.length > 0 && (
        <section style={panel}>
          <div style={styles?.panelHeader || {}}>
            <h3 style={styles?.panelTitle || {}}>Database observability overview</h3>
            <span style={{ color: "#A4AAB3", fontSize: "12px" }}>
              {busy ? "Checking database targets..." : `${allResults.length} of ${databases.length} database targets checked`}
            </span>
          </div>
          <div style={{ overflowX: "auto" }}>
            <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "12px", minWidth: "720px" }}>
              <thead>
                <tr style={{ color: "#A4AAB3", textAlign: "left" }}>
                  {["Database", "Engine", "Monitoring", "Registered tools", "Collectors", "Last collected", "Details"].map((heading) => (
                    <th key={heading} style={{ padding: "8px 12px", fontWeight: 500 }}>{heading}</th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {databases.map((target) => {
                  const result = allResults.find((item) => item.name === target.name);
                  const targetCollectors = result?.collectors || [];
                  const registeredTools = targetCollectors.filter((item) => item.status === "registered");
                  const targetAgents = targetCollectors.reduce((count, item) => count + (Array.isArray(item.agents) ? item.agents.length : 0), 0);
                  const targetRunning = targetCollectors.reduce((count, item) => count + (Array.isArray(item.agents) ? item.agents.filter((agent) => agent.status === "Running").length : 0), 0);
                  const monitor = result?.monitor;
                  const upLabel = monitor?.up === 1 ? "Up" : monitor?.up === 0 ? "Down" : "No data";
                  const upColor = monitor?.up === 1 ? "#56D364" : monitor?.up === 0 ? "#F28B82" : "#E3B341";
                  return (
                    <tr key={target.name} style={{ borderTop: "1px solid #313742" }}>
                      <td style={{ padding: "9px 12px", fontWeight: 500 }}>{target.name}</td>
                      <td style={{ padding: "9px 12px", color: "#C9CED5" }}>{target.engine}</td>
                      <td style={{ padding: "9px 12px", color: result?.message ? (result.notice ? "#E3B341" : "#F28B82") : upColor }}>
                        {result ? (result.message ? (result.notice ? "Not available yet" : "Check failed") : upLabel) : "Waiting"}
                      </td>
                      <td style={{ padding: "9px 12px" }}>
                        {result ? `${registeredTools.length}/${targetCollectors.length}` : "-"}
                      </td>
                      <td style={{ padding: "9px 12px" }}>
                        {result ? (targetAgents ? `${targetRunning}/${targetAgents} running` : "-") : "-"}
                      </td>
                      <td style={{ padding: "9px 12px", color: "#A4AAB3" }}>
                        {clock(monitor?.last_sample)}
                      </td>
                      <td style={{ padding: "9px 12px" }}>
                        <button
                          type="button"
                          style={btn}
                          disabled={busy && !result}
                          onClick={() => {
                            setSelected(target.name);
                            setState(null); setCollectors([]); setChecks([]); setMessage("");
                            check(target.name);
                          }}
                        >
                          Details
                        </button>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
          {allResults.some((item) => item.message) && (
            <div style={{ padding: "8px 12px", fontSize: "11px", color: "#A4AAB3" }}>
              Some checks are not yet available. Select Details for the individual response and diagnostic checks.
            </div>
          )}
        </section>
      )}

      {selected !== "__all__" && (message || checks.length > 0) && (
        <section style={{ ...panel, padding: "10px 12px", ...mono, fontSize: "12px", lineHeight: 1.9 }}>
          {checks.map((line, i) => (
            <div key={i}><span style={{ color: line.status === "PASS" ? "#56D364" : line.status === "WARN" ? "#E3B341" : "#F28B82" }}>{line.status}</span>{"  "}{line.text}</div>
          ))}
          {message && <div style={{ color: notice ? "#C9CED5" : "#F28B82", fontFamily: "var(--font-sans)" }}>{message}</div>}
        </section>
      )}

      {selected !== "__all__" && state && (
        <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(170px, 1fr))", gap: "12px" }}>
          {[
            ["Registered in PMM", state.registered ? "Yes" : "No", state.registered ? "#56D364" : "#F28B82"],
            ["Collectors running", agents.length ? `${running} of ${agents.length}` : "-", agents.length && running === agents.length ? "#56D364" : "#E3B341"],
            ["Database up (PMM)", state.up === 1 ? "Up" : state.up === 0 ? "Down" : "No data yet", state.up === 1 ? "#56D364" : state.up === 0 ? "#F28B82" : "#E3B341"],
            ["Last collected", clock(state.last_sample), state.sample_age_s > 120 ? "#E3B341" : "#F3F6FA", `${sampleAge(state)}; checked at ${clock(state.checked_at)}`],
          ].map(([label, value, color, note]) => (
            <div key={label} style={card}>
              <div style={{ fontSize: "12px", color: "#A4AAB3" }}>{label}</div>
              <div style={{ fontSize: "17px", fontWeight: 500, marginTop: "4px", color }}>{value}</div>
              {note && <div style={{ fontSize: "11px", color: "#A4AAB3", marginTop: "2px" }}>{note}</div>}
            </div>
          ))}
        </div>
      )}

      {selected && selected !== "__all__" && (
        <section style={panel}>
          <div style={styles?.panelHeader || {}}>
            <h3 style={styles?.panelTitle || {}}>Collector</h3>
            <span style={{ color: "#A4AAB3", fontSize: "12px" }}>Where RunShore sends this database's monitoring{state && state.checked_at ? `, checked at ${clock(state.checked_at)}` : ""}</span>
          </div>
          {collectors.length === 0 ? (
            <div style={{ padding: "10px 12px", fontSize: "12px", color: "#A4AAB3" }}>{busy ? "Checking..." : "Press Check monitoring."}</div>
          ) : (
            <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "12px" }}>
              <tbody>
                {collectors.map((c) => {
                  const [word, color] = COLLECTOR_STATUS[c.status] || [c.status, "#A4AAB3"];
                  const cell = { padding: "7px 12px", borderTop: "1px solid #313742" };
                  return [
                    <tr key={c.tool}>
                      <td style={{ ...cell, fontWeight: 500 }}>{c.label}</td>
                      <td style={{ ...cell, color, whiteSpace: "nowrap" }}>{word}</td>
                      <td style={{ ...cell, color: "#A4AAB3" }}>{c.detail || ""}</td>
                    </tr>,
                    ...(Array.isArray(c.agents) ? c.agents : []).map((a) => (
                      <tr key={`${c.tool}-${a.type}`}>
                        <td style={{ ...cell, paddingLeft: "28px", ...mono, color: "#C9CED5" }}>{a.type}</td>
                        <td style={{ ...cell, color: a.status === "Running" ? "#56D364" : "#E3B341", whiteSpace: "nowrap" }}>{a.status}</td>
                        <td style={{ ...cell, color: "#A4AAB3" }}>{c.label} collector; reads the database with the read-only account</td>
                      </tr>
                    )),
                  ];
                })}
              </tbody>
            </table>
          )}
        </section>
      )}
      <div style={{ ...card, fontSize: "12px", color: "#A4AAB3", lineHeight: 1.6 }}>
        {selected === "__all__"
          ? "The overview checks every database in the selected operating context. Select Details to inspect an individual database and open its supported dashboards."
          : `Dashboards open in PMM at https://127.0.0.1:18443 (RunShore starts the port forward). On the Mac viewing the Linux VM, the PMM tunnel must be running for the link to open. Monitoring separation is by labels: environment=${db?.owner === "runshore" ? "inhouse" : "customer"}, customer=${db?.customer || "-"}. Sybase ASE is not supported by PMM.`
        }
      </div>
    </div>
  );
}
RS_EOF_FILE
  cat > "$WORK/new/ActivityPanel.jsx" <<'RS_EOF_FILE'
// dbplat-observe-activity: Customer Integration > Activity.
// What the customer's own application is doing, read from the statistics the
// database already keeps (performance_schema for MySQL). RunShore never
// generates load here and never resets the statistics (a reset is a write).
import { useCallback, useEffect, useState } from "react";
import { getCustomerDatabaseActivity, listCustomerDatabases, readCustomerDatabaseActivity } from "./observeApi";
import { dbOptionLabel } from "./dbContext";

const btnMain = {
  height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #347D63", background: "#246B52",
  color: "#FFFFFF", fontSize: "12px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)",
};
const cell = { padding: "7px 12px", borderTop: "1px solid #313742", verticalAlign: "top" };
const head = { padding: "7px 12px", fontWeight: 500, color: "#A4AAB3", textAlign: "left" };
const num = { ...cell, textAlign: "right", fontVariantNumeric: "tabular-nums", whiteSpace: "nowrap" };
const card = { background: "#262B34", border: "1px solid #313742", borderRadius: "6px", padding: "10px 12px", minWidth: 0 };
const mono = { fontFamily: "var(--font-mono, monospace)", wordBreak: "break-word" };

const fmt = (v, digits = 0) => (v === null || v === undefined || Number.isNaN(Number(v)) ? "-" : Number(v).toLocaleString(undefined, { maximumFractionDigits: digits }));

// rates turns two status readings into per-second values.
function rates(before, after, interval) {
  if (!before || !after) return {};
  const up = Number(after.Uptime) - Number(before.Uptime);
  const secs = up > 0 ? up : Number(interval) || 5;
  const r = (k) => Math.max(0, (Number(after[k]) - Number(before[k])) / secs);
  return {
    qps: r("Questions"), selects: r("Com_select"),
    writes: r("Com_insert") + r("Com_update") + r("Com_delete"),
    commits: r("Com_commit") + r("Com_rollback"),
    lockWaits: Number(after.Innodb_row_lock_waits) - Number(before.Innodb_row_lock_waits),
    slow: Number(after.Slow_queries) - Number(before.Slow_queries),
  };
}

function Section({ styles, title, note, children }) {
  return (
    <section style={styles?.panel || {}}>
      <div style={styles?.panelHeader || {}}>
        <h3 style={styles?.panelTitle || {}}>{title}</h3>
        {note && <span style={{ color: "#A4AAB3", fontSize: "12px" }}>{note}</span>}
      </div>
      <div style={{ overflowX: "auto" }}>{children}</div>
    </section>
  );
}

function QueryTable({ rows }) {
  if (!rows.length) {
    return <div style={{ padding: "12px", color: "#A4AAB3", fontSize: "12px" }}>No application statements recorded yet. Let the application run, then take another reading.</div>;
  }
  return (
    <table style={{ width: "100%", minWidth: "900px", borderCollapse: "collapse", fontSize: "12px" }}>
      <thead>
        <tr>
          <th style={head}>Statement (values shown as ?)</th><th style={head}>Schema</th>
          <th style={{ ...head, textAlign: "right" }}>Runs</th><th style={{ ...head, textAlign: "right" }}>Total</th>
          <th style={{ ...head, textAlign: "right" }}>Average</th><th style={{ ...head, textAlign: "right" }}>Rows read / sent</th>
          <th style={{ ...head, textAlign: "right" }}>Without index</th>
        </tr>
      </thead>
      <tbody>
        {rows.map((q, i) => {
          const ratio = Number(q.rows_sent) > 0 ? Number(q.rows_examined) / Number(q.rows_sent) : null;
          return (
            <tr key={i}>
              <td style={{ ...cell, ...mono, maxWidth: "460px" }}>{q.digest}</td>
              <td style={cell}>{q.schema || "-"}</td>
              <td style={num}>{fmt(q.count)}</td>
              <td style={num}>{fmt(q.total_s, 3)} s</td>
              <td style={num}>{fmt(q.avg_ms, 2)} ms</td>
              <td style={{ ...num, color: ratio !== null && ratio > 100 ? "#E3B341" : undefined }}>
                {fmt(q.rows_examined)} / {fmt(q.rows_sent)}{ratio !== null ? ` (${fmt(ratio, 0)}:1)` : ""}
              </td>
              <td style={{ ...num, color: Number(q.no_index_used) > 0 ? "#E3B341" : undefined }}>{fmt(q.no_index_used)}</td>
            </tr>
          );
        })}
      </tbody>
    </table>
  );
}

export default function ActivityPanel({ styles }) {
  const [databases, setDatabases] = useState([]);
  const [selected, setSelected] = useState("");
  const [reading, setReading] = useState(null);
  const [message, setMessage] = useState("");
  const [notice, setNotice] = useState(false); // a 409 answer is a notice ("not available yet"), not an error
  const [checks, setChecks] = useState([]);
  const [busy, setBusy] = useState(false);

  const loadSaved = useCallback(async (name) => {
    setReading(null);
    setChecks([]);
    setMessage(""); setNotice(false);
    if (!name) return;
    try {
      const data = await getCustomerDatabaseActivity(name);
      setReading(data.activity || null);
      setChecks(data.activity?.checks || []);
    } catch (error) {
      if (error.status !== 404) { setMessage(error.message); setNotice(error.status === 409); } // 404 here just means "not read yet"
    }
  }, []);

  useEffect(() => {
    const timer = setTimeout(async () => {
      try {
        const data = await listCustomerDatabases();
        const list = Array.isArray(data.databases) ? data.databases : [];
        setDatabases(list);
        if (list.length) {
          setSelected(list[0].name);
          loadSaved(list[0].name);
        }
      } catch (error) {
        setMessage(error.message); setNotice(error.status === 409);
      }
    }, 0);
    return () => clearTimeout(timer);
  }, [loadSaved]);

  const run = async () => {
    if (!selected) return;
    setBusy(true);
    setMessage(""); setNotice(false);
    setChecks([]);
    try {
      const data = await readCustomerDatabaseActivity(selected);
      setReading(data.activity || null);
      setChecks(data.checks || []);
    } catch (error) {
      setMessage(error.message); setNotice(error.status === 409);
      setChecks(error.checks || []);
    } finally {
      setBusy(false);
    }
  };

  const a = reading?.activity || {};
  const r = rates(a.status_before, a.status_after, a.interval_s);
  const after = a.status_after || {};
  const byTime = a.top_by_time || [];
  const byCount = a.top_by_count || [];
  const waits = a.waits || [];
  const adminRows = a.admin_statements || [];
  const noIndex = byTime.concat(byCount).filter((q, i, all) => Number(q.no_index_used) > 0 && all.findIndex((x) => x.digest === q.digest) === i);

  return (
    <div className="runshore-activity-panel" style={{ display: "flex", flexDirection: "column", gap: "12px", minWidth: 0, minHeight: 0, height: "100%", overflow: "hidden" }}>
      <style>{`
        .runshore-activity-workspace { min-height: 0; }
        .runshore-activity-panel > .runshore-activity-scroll {
          flex: 1 1 auto; min-height: 0; overflow: auto;
          overscroll-behavior: contain; scrollbar-gutter: stable; padding-right: 3px;
        }
        .runshore-activity-panel > section:first-of-type { flex: 0 0 auto; position: relative; z-index: 1; }
        .runshore-activity-scroll > section { margin-bottom: 12px; }
        @media (max-width: 760px) {
          .runshore-activity-workspace { height: calc(100svh - 150px) !important; gap: 12px !important; }
          .runshore-activity-workspace > nav { flex-basis: 156px !important; width: 156px !important; min-width: 140px !important; }
        }
      `}</style>
      <section style={{ ...(styles?.panel || {}), padding: "12px", flexDirection: "row", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
        <label style={{ display: "flex", alignItems: "center", gap: "8px", fontSize: "12px", color: "#A4AAB3" }}>
          Database
          <select style={{ ...(styles?.formSelect || {}), width: "260px" }} value={selected}
            onChange={(e) => { setSelected(e.target.value); loadSaved(e.target.value); }}>
            {databases.length === 0 && <option value="">None yet: add one under Connect</option>}
            {databases.map((d) => <option key={d.name} value={d.name}>{dbOptionLabel(d)}</option>)}
          </select>
        </label>
        <button type="button" style={btnMain} disabled={busy || !selected} onClick={run}>{busy ? "Reading (about 10 s)..." : "Take a reading"}</button>
        <span style={{ color: "#A4AAB3", fontSize: "12px" }}>
          {reading ? `Last reading ${a.collected_at || ""}` : "Read-only: statistics the database already keeps. RunShore generates no load."}
        </span>
      </section>

      <div className="runshore-activity-scroll">
      {(message || checks.length > 0) && (
        <section style={{ ...(styles?.panel || {}), padding: "10px 12px", ...mono, fontSize: "12px", lineHeight: 1.9 }}>
          {checks.map((line, i) => (
            <div key={i}>
              <span style={{ color: line.status === "PASS" ? "#56D364" : line.status === "WARN" ? "#E3B341" : "#F28B82" }}>{line.status}</span>{"  "}{line.text}
            </div>
          ))}
          {message && <div style={{ color: notice ? "#C9CED5" : "#F28B82", fontFamily: "var(--font-sans)" }}>{message}</div>}
        </section>
      )}

      {reading && (
        <>
          <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(140px, 1fr))", gap: "12px" }}>
            {[
              ["Queries / s", fmt(r.qps, 1)],
              ["Reads / s", fmt(r.selects, 1)],
              ["Writes / s", fmt(r.writes, 1)],
              ["Explicit commits / s", fmt(r.commits, 1)],
              ["Connections", `${fmt(after.Threads_connected)} (peak ${fmt(after.Max_used_connections)})`],
              ["Running now", fmt(after.Threads_running)],
              ["Lock waits", `${fmt(r.lockWaits)} in 5 s, ${a.lock_waits_now ?? "-"} now`],
              ["Slow queries", `${fmt(r.slow)} in 5 s`],
            ].map(([label, value]) => (
              <div key={label} style={card}>
                <div style={{ fontSize: "12px", color: "#A4AAB3" }}>{label}</div>
                <div style={{ fontSize: "17px", fontWeight: 500, marginTop: "4px", color: "#F3F6FA" }}>{value}</div>
              </div>
            ))}
          </div>

          <div style={{ ...card, fontSize: "12px", color: "#C9CED5", lineHeight: 1.7 }}>
            Rates are from two readings 5 seconds apart. Statement totals below are counted since {a.statistics_since || "the database started"} ({a.engine === "postgresql" ? "pg_stat_statements; they start again when its statistics are reset" : "they start again when MySQL restarts"}; RunShore never resets them).
            {a.replica ? ` This database is a replica${a.replica_lag_s !== null && a.replica_lag_s !== undefined ? `, ${a.replica_lag_s} s behind its source` : ""}.` : " This database is not a replica."}
          </div>

          {noIndex.length > 0 && (
            <Section styles={styles} title="Statements running without an index" note="Finding: candidates for an index or a query change">
              <QueryTable rows={noIndex} />
            </Section>
          )}
          <Section styles={styles} title="Top statements by total time" note="Where the database spends its time">
            <QueryTable rows={byTime} />
          </Section>
          <Section styles={styles} title="Top statements by number of runs" note="What the application runs most">
            <QueryTable rows={byCount} />
          </Section>
          {adminRows.length > 0 && (
            <Section styles={styles} title="Administration and maintenance" note="Accounts, grants, flushes, backup locks, health checks: kept apart from the application's statements">
              <QueryTable rows={adminRows} />
            </Section>
          )}
          <Section styles={styles} title="Waits" note={a.engine === "postgresql" ? "Sessions waiting now, by wait event" : "Top wait events since MySQL started"}>
            <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "12px" }}>
              <thead><tr><th style={head}>Event</th><th style={{ ...head, textAlign: "right" }}>Count</th><th style={{ ...head, textAlign: "right" }}>Total</th></tr></thead>
              <tbody>
                {waits.map((w) => <tr key={w.event}><td style={{ ...cell, ...mono }}>{w.event}</td><td style={num}>{fmt(w.count)}</td><td style={num}>{fmt(w.total_s, 3)} s</td></tr>)}
              </tbody>
            </table>
          </Section>
        </>
      )}
      </div>
    </div>
  );
}
RS_EOF_FILE
  cat > "$WORK/new/CustomerDatabasesPanel.jsx" <<'RS_EOF_FILE'
// dbplat-observe-connect: OBSERVE > Connect, and OBSERVE ADMIN.
// runshore-registration-v1: observability registration is the common Registration panel
// (../shared/ObsRegistration.jsx): one database, many tools, chosen by the user.
// Lists customer databases and adds new ones. Registration always starts here,
// in both directions:
//   pull -- RunShore connects out to the customer database (host, port, account).
//   push -- the customer's host sends to RunShore (an agent pack is generated).
// The monitoring account must not be able to change data; the backend refuses
// accounts with data-changing or admin rights at Test connection.
import { useCallback, useEffect, useRef, useState } from "react";
import {
  ObserveNotAvailable,
  addCustomerDatabase,
  editCustomerDatabase,
  listCustomerDatabases,
  registerCustomerDatabase,
  removeCustomerDatabase,
  testCustomerDatabase,
  unregisterCustomerDatabase,
  getRegistrationStatus,
} from "./observeApi";
import { isLive, readAppMode } from "./observeMode";
import ContextBadge from "./ContextBadge";
import { RegistrationCell, RegistrationDrawer } from "../shared/ObsRegistration";
import { OBS_TOOLS } from "../shared/obsTools";

const ENGINES = [
  { id: "mysql", label: "MySQL", port: 3306, short: "mysql" },
  { id: "postgresql", label: "PostgreSQL", port: 5432, short: "pg" },
  { id: "mongodb", label: "MongoDB (coming)", port: 27017, short: "mongo" },
  { id: "sybase", label: "Sybase ASE (coming)", port: 5000, short: "ase" },
];

// Use the existing registration matrix: PMM supports MySQL, PostgreSQL and
// MongoDB; New Relic and Splunk also support SAP ASE.
const DEMO_COLLECTORS = OBS_TOOLS; // one list for every workspace (runshore-registration-v1)
const isDemoRow = (db) => Boolean(db?.deployed)
  || String(db?.context || "").toUpperCase() === "DEMO"
  || (String(db?.owner || "").toLowerCase() === "runshore" && /^demo-(mysql|postgresql|mongodb|sybase)$/.test(String(db?.name || "")));

// Saved RunShore DEMO MySQL/PostgreSQL records use the existing OBSERVE
// customer_db.sh registration path (the proven MySQL template). Synthetic
// deployed rows and other engines/tools use the shared REGISTRATION pipeline.
const usesSavedObservePMM = (db) => {
  const engine = String(db?.engine || "").toLowerCase();
  return !db?.deployed
    && String(db?.context || "").toUpperCase() === "DEMO"
    && String(db?.owner || "").toLowerCase() === "runshore"
    && ["mysql", "postgresql"].includes(engine)
    && String(db?.name || "").toLowerCase() === `demo-${engine}`;
};

const demoScope = (db) => {
  const value = String(db?.where || "kubernetes").trim().toLowerCase();
  return ["docker", "kubernetes", "aws", "azure", "gcp"].includes(value) ? value : "kubernetes";
};

// slug turns "Acme WordPress" into "acme-wordpress" (the name rule).
const slug = (text) => text.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+/, "").slice(0, 41);
const suggestName = (customer, engine) => {
  const base = slug(customer).replace(/-+$/, "");
  const short = (ENGINES.find((e) => e.id === engine) || {}).short || engine;
  return base ? `${base}-${short}` : "";
};

const EMPTY_FORM = {
  customer: "",
  name: "",
  engine: "mysql",
  direction: "pull",
  location: "another",
  host: "",
  port: "3306",
  database: "",
  user: "runshore_monitor",
  password: "",
};

const NAME_PATTERN = /^[a-z0-9][a-z0-9-]{1,40}$/;

const btn = {
  height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A",
  background: "#272C36", color: "#E3E7EC", fontSize: "12px", fontWeight: 500, cursor: "pointer",
  fontFamily: "var(--font-sans)",
};
const btnMain = { ...btn, background: "#246B52", borderColor: "#347D63", color: "#FFFFFF" };
const btnStop = { ...btn, background: "#383C40", borderColor: "#C66A6A", color: "#F0B1B1" }; // runshore-consistent-demo-v1: stop-type
// While an action runs, only the pressed button pulses and names the action ("Registering...").
// The Status column stays as it is until the action has finished (then the list is reloaded).
const WORKING = { Test: "Testing...", Register: "Registering...", Unregister: "Unregistering...", Remove: "Removing...", Save: "Saving..." };
const PULSE_CSS = "@keyframes rsObservePulse{0%,100%{opacity:1}50%{opacity:.4}}";
const pulse = { animation: "rsObservePulse 1.2s ease-in-out infinite" };
const btnWorking = { ...btn, background: "#1F2A3A", borderColor: "#2E4A66", color: "#79B8FF", cursor: "wait", opacity: 1, ...pulse };
const label = { display: "flex", flexDirection: "column", gap: "5px", fontSize: "12px", color: "#A4AAB3" };
const pill = (tone) => {
  const tones = {
    ok: { background: "#12261E", color: "#56D364", border: "#1F5133" },
    warn: { background: "#2D2410", color: "#E3B341", border: "#5C4813" },
    bad: { background: "#2D1517", color: "#F28B82", border: "#6B2C2F" },
    info: { background: "#1F2A3A", color: "#79B8FF", border: "#2E4A66" },
  };
  const t = tones[tone] || tones.info;
  return { display: "inline-block", padding: "2px 8px", borderRadius: "10px", fontSize: "12px", background: t.background, color: t.color, border: `1px solid ${t.border}` };
};

// statusPill: the database's own state. Observability registration has its own column.
function statusPill(db) {
  if (db.deployed) return db.status === "running" ? <span style={pill("ok")}>Running</span> : <span style={pill("warn")}>Stopped</span>;
  if (db.direction === "push" && db.agentPending) return <span style={pill("info")}>Waiting for agent</span>;
  if (db.lastResult === "OK") return <span style={pill("ok")}>Connected</span>;
  if (db.lastResult) return <span style={pill("bad")}>Last check failed</span>;
  return <span style={pill("info")}>Not tested</span>;
}

export default function CustomerDatabasesPanel({ styles, onDemoRegistrationAction, onToolAction, isToolRunning }) {
  const [rows, setRows] = useState([]);
  const [available, setAvailable] = useState(true);
  const [loadError, setLoadError] = useState("");
  const [form, setForm] = useState(EMPTY_FORM);
  const [adminOpen, setAdminOpen] = useState(false);
  const [formError, setFormError] = useState("");
  const [busy, setBusy] = useState("");
  const [result, setResult] = useState(null);
  const [nameTouched, setNameTouched] = useState(false);
  const [editing, setEditing] = useState("");
  const [refreshing, setRefreshing] = useState(false);
  const [lastUpdated, setLastUpdated] = useState("");
  const [demoRegistrations, setDemoRegistrations] = useState({});
  const [drawer, setDrawer] = useState(null); // database names open in the Registration panel
  const [regBusy, setRegBusy] = useState(false);
  const loadInFlight = useRef(false);
  const live = isLive(readAppMode());

  const load = useCallback(async (showRefreshing = false) => {
    if (loadInFlight.current) return;
    loadInFlight.current = true;
    if (showRefreshing) setRefreshing(true);
    try {
      const data = await listCustomerDatabases();
      const nextRows = Array.isArray(data.databases) ? data.databases : [];
      setRows(nextRows);
      setAvailable(true);
      setLoadError("");

      // Read registration state for each deployed DEMO database. Keep the
      // existing OBSERVE record authoritative for PMM on saved MySQL/PostgreSQL
      // DEMO rows; those records use the proven customer_db.sh workflow.
      const demoRows = nextRows.filter(isDemoRow);
      const registrationEntries = await Promise.all(demoRows.map(async (db) => {
        const toolEntries = await Promise.all(DEMO_COLLECTORS.map(async (tool) => {
          if (!tool.engines.includes(db.engine)) {
            return [tool.id, { status: "not_supported", reason: `${tool.label} does not support ${db.engine}.` }];
          }
          if (tool.id === "pmm" && usesSavedObservePMM(db)) {
            return [tool.id, { status: db.registered ? "registered" : "not_registered", reason: "Status follows the existing OBSERVE registration record." }];
          }
          try {
            const status = await getRegistrationStatus(db.engine, tool.id, demoScope(db));
            return [tool.id, { status: status.registered ? "registered" : "not_registered", reason: status.reason || "" }];
          } catch (error) {
            return [tool.id, { status: "unknown", reason: error instanceof Error ? error.message : String(error) }];
          }
        }));
        return [db.name, Object.fromEntries(toolEntries)];
      }));
      setDemoRegistrations(Object.fromEntries(registrationEntries));
      setLastUpdated(new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" }));
    } catch (error) {
      if (error instanceof ObserveNotAvailable) {
        setAvailable(false);
        setLoadError("");
      } else {
        setLoadError(error.message);
      }
    } finally {
      loadInFlight.current = false;
      if (showRefreshing) setRefreshing(false);
    }
  }, []);

  useEffect(() => {
    const initial = window.setTimeout(() => load(true), 0);
    const poller = window.setInterval(() => {
      if (document.visibilityState !== "hidden") load(false);
    }, 15000);
    const onInventoryRefresh = () => load(true);
    const onVisibility = () => {
      if (document.visibilityState === "visible") load(false);
    };
    window.addEventListener("dbplat:databases-refresh", onInventoryRefresh);
    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      window.clearTimeout(initial);
      window.clearInterval(poller);
      window.removeEventListener("dbplat:databases-refresh", onInventoryRefresh);
      document.removeEventListener("visibilitychange", onVisibility);
    };
  }, [load]);

  // The action running on this row ("Test", "Register", ...), or "".
  const busyOn = (name) => Object.keys(WORKING).find((verb) => busy === `${verb} ${name}`) || "";

  const update = (field) => (event) => {
    const raw = event.target.value;
    const value = field === "name" ? slug(raw) : raw;
    if (field === "name") setNameTouched(value !== "");
    setFormError("");
    setForm((current) => {
      const next = { ...current, [field]: value };
      if ((field === "customer" || field === "engine") && !nameTouched) {
        next.name = suggestName(next.customer, next.engine);
      }
      if (field === "engine") {
        const engine = ENGINES.find((e) => e.id === value);
        if (engine) next.port = String(engine.port);
      }
      if (field === "location" && value === "this") next.host = "";
      return next;
    });
  };

  const validate = () => {
    if (!form.customer.trim()) return "Enter the customer name.";
    if (!NAME_PATTERN.test(form.name)) return "Name: 2-41 characters, lower case letters, digits and dashes.";
    const port = Number(form.port);
    if (!Number.isInteger(port) || port < 1 || port > 65535) return "Enter a port between 1 and 65535.";
    if (form.direction === "pull" && form.location === "another" && !form.host.trim()) return "Enter the host name or IP address.";
    if (form.engine === "postgresql" && !form.database.trim()) return "Enter the database the application uses (for example django): RunShore reads its statement statistics there.";
    if (!form.user.trim()) return "Enter the monitoring account.";
    if (!form.password && !editing) return "Enter the monitoring account's password.";
    return "";
  };

  const run = async (label, action) => {
    setBusy(label);
    setResult(null);
    try {
      const data = await action();
      setResult({ ok: true, title: label, lines: data.checks || data.lines || [], message: data.message || "" });
      await load();
    } catch (error) {
      setResult({ ok: false, title: label, lines: error.checks || [], message: error.message });
    } finally {
      setBusy("");
    }
  };

  // statesFor: each observability tool's registration state for one database.
  // Customer databases keep the OBSERVE record (PMM); DEMO databases ask the shared pipeline.
  const statesFor = (db) => {
    if (isDemoRow(db)) return demoRegistrations[db.name] || {};
    return { pmm: { status: db.registered ? "registered" : "not_registered", reason: db.lastChecked ? `Last checked ${db.lastChecked}` : "" } };
  };

  // runshore-tool-guard-v1: is the tool running (true / false / null = unknown on this screen),
  // and is any database on this screen registered with it (then Stop is not offered).
  const toolRunning = (id) => (typeof isToolRunning === "function" ? Boolean(isToolRunning(id)) : null);
  const toolInUse = (id) => rows.some((db) => statesFor(db)?.[id]?.status === "registered");
  const executeToolAction = async (tool, action) => {
    if (typeof onToolAction !== "function") return { ok: false, message: "Starting and stopping tools is not available on this screen." };
    const status = await onToolAction({ tool: tool.id, action });
    if (status === "success") return { ok: true, message: `${tool.label} ${action === "Start" ? "started" : "stopped"}. Full output is in the Activity log.` };
    return { ok: false, message: status === "busy" ? "Another RunShore operation is already running. Wait for it to finish." : `Finished with status ${status || "unknown"}. See the Activity log.` };
  };

  // executeRegistration runs one Test / Register / Unregister for one tool on one database,
  // through the path that workspace already uses, and reports the result to the panel.
  const executeRegistration = async (db, tool, action) => {
    try {
      if (action === "Register" && toolRunning(tool.id) === false) {
        return { ok: false, message: `${tool.label} is not running. Start it first.` };
      }
      const customerRow = !isDemoRow(db);
      if (customerRow && tool.id !== "pmm") {
        return { ok: false, message: `${tool.label} registration for customer databases is not available yet.` };
      }
      if (customerRow || (tool.id === "pmm" && usesSavedObservePMM(db))) {
        const data = action === "Test"
          ? await testCustomerDatabase(db.name)
          : action === "Register"
            ? await registerCustomerDatabase(db.name)
            : await unregisterCustomerDatabase(db.name);
        return { ok: true, lines: data.checks || [], message: data.message || "" };
      }
      if (typeof onDemoRegistrationAction !== "function") {
        return { ok: false, message: "Registration is not connected on this screen. Reload the page; if it persists, report it." };
      }
      const status = await onDemoRegistrationAction({ database: db.engine, tool: tool.id, action });
      if (status !== "success") {
        return { ok: false, message: status === "busy" ? "Another RunShore operation is already running. Wait for it to finish." : `Finished with status ${status || "unknown"}. See the Activity log.` };
      }
      return { ok: true, message: "Full output is in the Activity log." };
    } catch (error) {
      return { ok: false, lines: error?.checks || [], message: error instanceof Error ? error.message : String(error) };
    }
  };

  const drawerDbs = (drawer || []).map((n) => rows.find((r) => r.name === n)).filter(Boolean);

  const save = () => {
    const problem = validate();
    if (problem) {
      setFormError(problem);
      return;
    }
    run("Save", async () => {
      const data = editing
        ? await editCustomerDatabase(editing, { customer: form.customer, location: form.location, host: form.host, port: Number(form.port), database: form.database, user: form.user, password: form.password })
        : await addCustomerDatabase({ ...form, port: Number(form.port) });
      setForm(EMPTY_FORM);
      setNameTouched(false);
      setEditing("");
      return data;
    });
  };

  const startEdit = (db) => {
    setAdminOpen(true);
    setEditing(db.name);
    setNameTouched(true);
    setFormError("");
    setForm({ customer: db.customer, name: db.name, engine: db.engine, direction: db.direction, location: db.location, host: db.host || "", port: String(db.port), database: db.database || "", user: db.user, password: "" });
  };

  const cancelEdit = () => {
    setEditing("");
    setNameTouched(false);
    setFormError("");
    setForm(EMPTY_FORM);
  };

  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};

  return (
    <div className="runshore-observe-connect" style={{ display: "flex", flexDirection: "column", gap: "16px" }}>
      <style>{`.runshore-observe-connect input::placeholder { color: #6B7280; font-style: italic; } ${PULSE_CSS}`}</style>
      {!available && (
        <div style={{ ...pill("info"), borderRadius: "6px", padding: "10px 12px", lineHeight: 1.6 }}>
          This screen is ready, but this RunShore version cannot store or register customer databases yet.
          That arrives in the next update (pull connections first, for MySQL).
        </div>
      )}
      {loadError && <div style={{ ...pill("bad"), borderRadius: "6px", padding: "10px 12px" }}>{loadError}</div>}

      <section style={panel}>
        <div style={{ ...header, justifyContent: "space-between", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
          <div style={{ display: "flex", flexDirection: "column", gap: "2px" }}>
            <h3 style={title}>{live ? "Customer databases" : "RunShore databases"}</h3>
            <span style={{ color: "#A4AAB3", fontSize: "12px" }}>{live ? "RunShore never changes customer data." : "Deployed by RunShore for the demo. Safe to change."}</span>
          </div>
          <div style={{ display: "flex", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
            {live && (
              <button
                type="button"
                style={adminOpen ? btnWorking : btn}
                aria-expanded={adminOpen}
                aria-controls="customer-db-admin"
                onClick={() => setAdminOpen((open) => !open)}
              >
                {adminOpen ? "Close administration ▴" : "Administration ▾"}
              </button>
            )}
            <span aria-live="polite" style={{ color: "#A4AAB3", fontSize: "11px" }}>Last updated: {lastUpdated || "not yet"}</span>
            <button type="button" aria-label="Refresh database inventory" style={refreshing ? btnWorking : btn} disabled={refreshing} onClick={() => load(true)}>
              {refreshing ? "Refreshing..." : "Refresh"}
            </button>
          </div>
        </div>
        <div style={{ overflowX: "auto" }}>
          <table style={{ width: "100%", minWidth: "880px", borderCollapse: "collapse", fontSize: "12px" }}>
            <thead>
              <tr style={{ color: "#A4AAB3", textAlign: "left" }}>
                {["Owner", "Customer", "Name", "Engine", "Direction", "Address", "Status", "Observability", "Last checked", "Actions"].map((h) => (
                  <th key={h} style={{ padding: "8px 12px", fontWeight: 500 }}>{h}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {rows.length === 0 && (
                <tr>
                  <td colSpan={10} style={{ padding: "14px 12px", color: "#A4AAB3", borderTop: "1px solid #313742" }}>
                    {live ? "No customer databases yet. Open Administration to add a connection." : "No demo databases yet. Deploy one with the Platform buttons above."}
                  </td>
                </tr>
              )}
              {rows.map((db) => (
                <tr key={db.name} style={{ borderTop: "1px solid #313742", background: drawer && drawer.includes(db.name) ? "#1B2433" : "transparent" }}>
                  <td style={{ padding: "9px 12px" }}><ContextBadge db={db} /></td>
                  <td style={{ padding: "9px 12px" }}>{db.customer}</td>
                  <td style={{ padding: "9px 12px" }}>{db.name}</td>
                  <td style={{ padding: "9px 12px" }}>{((ENGINES.find((e) => e.id === db.engine) || {}).label || db.engine).replace(" (coming)", "")}</td>
                  <td style={{ padding: "9px 12px" }}>{db.deployed ? "RunShore deployed" : db.direction === "push" ? "Customer sends" : "RunShore connects"}</td>
                  <td style={{ padding: "9px 12px", fontFamily: "var(--font-mono, monospace)" }}>
                    {db.deployed
                      ? `${db.where === "docker" ? "Docker" : "Kubernetes"} · ${db.host}`
                      : `${db.location === "this" ? `This machine${db.address ? ` (${db.address.split(":")[0]})` : ""}` : db.host}:${db.port}`}
                  </td>
                  <td style={{ padding: "9px 12px" }}>{statusPill(db)}</td>
                  <td style={{ padding: "6px 12px" }}>
                    <RegistrationCell db={db} states={statesFor(db)} toolRunning={toolRunning} isCustomer={!isDemoRow(db)} disabled={regBusy || Boolean(busy)} onOpen={() => setDrawer([db.name])} />
                  </td>
                  <td style={{ padding: "9px 12px", color: "#A4AAB3" }}>{db.lastChecked || "-"}</td>
                  <td style={{ padding: "9px 12px" }}>
                    {isDemoRow(db) ? (
                      <span style={{ color: "#A4AAB3" }}>{db.deployed ? "Deploy and destroy below" : "-"}</span>
                    ) : (
                    <div style={{ display: "flex", gap: "6px", flexWrap: "wrap" }}>
                      <button type="button" title="Test the connection and the monitoring account (read only)" style={busyOn(db.name) === "Test" ? btnWorking : btn} disabled={Boolean(busy) || regBusy} onClick={() => run(`Test ${db.name}`, () => testCustomerDatabase(db.name))}>{busyOn(db.name) === "Test" ? WORKING.Test : "Test connection"}</button>
                      {!db.registered && (
                        <button type="button" style={btn} disabled={Boolean(busy) || regBusy} onClick={() => startEdit(db)}>Edit</button>
                      )}
                      {!db.registered && (
                        <button type="button" style={busyOn(db.name) === "Remove" ? btnWorking : btnStop} disabled={Boolean(busy) || regBusy} onClick={() => run(`Remove ${db.name}`, () => removeCustomerDatabase(db.name))}>{busyOn(db.name) === "Remove" ? WORKING.Remove : "Remove"}</button>
                      )}
                    </div>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {drawer && drawerDbs.length > 0 && (
        <RegistrationDrawer
          key={drawer.join(",")}
          styles={styles}
          dbs={drawerDbs}
          statesFor={statesFor}
          isCustomer={live}
          execute={executeRegistration}
          toolRunning={toolRunning}
          toolInUse={toolInUse}
          onToolAction={executeToolAction}
          onBusy={setRegBusy}
          onDone={() => load(true)}
          onClose={() => setDrawer(null)}
        />
      )}

      {result && (
        <section style={{ ...panel, padding: "10px 12px", fontFamily: "var(--font-mono, monospace)", fontSize: "12px", lineHeight: 1.9 }}>
          <div style={{ color: result.ok ? "#56D364" : "#F28B82", fontFamily: "var(--font-sans)" }}>
            {result.title}: {result.ok ? "done" : "failed"}
          </div>
          {result.lines.map((line, i) => (
            <div key={i}>
              <span style={{ color: line.status === "PASS" ? "#56D364" : line.status === "WARN" ? "#E3B341" : "#F28B82" }}>{line.status}</span>{"  "}{line.text}
            </div>
          ))}
          {result.message && <div style={{ color: "#C9CED5", whiteSpace: "pre-wrap" }}>{result.message}</div>}
        </section>
      )}

      {live && adminOpen && (<section id="customer-db-admin" style={{ ...panel, maxHeight: "calc(100svh - 260px)", overflowY: "auto" }}>
          <div style={header}>
            <h3 style={title}>{editing ? `Edit ${editing}` : "Customer administration · Add database"}</h3>
            {editing && <span style={{ color: "#A4AAB3", fontSize: "12px" }}>Name, engine and direction stay the same</span>}
          </div>
          <div style={{ padding: "14px 12px", display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(240px, 1fr))", gap: "12px 16px" }}>
            <label style={label}>Customer<input style={styles?.formSelect} value={form.customer} onChange={update("customer")} placeholder="for example acme" /></label>
            <label style={label}>Name in RunShore<input style={styles?.formSelect} value={form.name} onChange={update("name")} placeholder="filled in from Customer and Engine" disabled={Boolean(editing)} /></label>
            <label style={label}>Engine
              <select style={styles?.formSelect} value={form.engine} onChange={update("engine")} disabled={Boolean(editing)}>
                {ENGINES.map((e) => <option key={e.id} value={e.id}>{e.label}</option>)}
              </select>
            </label>
            <label style={label}>Direction
              <select style={styles?.formSelect} value={form.direction} onChange={update("direction")} disabled={Boolean(editing)}>
                <option value="pull">RunShore connects to it (pull)</option>
                <option value="push">Customer sends to RunShore (push, coming)</option>
              </select>
            </label>
            {form.direction === "pull" && (
              <label style={label}>Location
                <select style={styles?.formSelect} value={form.location} onChange={update("location")}>
                  <option value="this">This machine</option>
                  <option value="another">Another machine</option>
                </select>
              </label>
            )}
            {form.direction === "pull" && form.location === "another" && (
              <label style={label}>Host name or IP address<input style={styles?.formSelect} value={form.host} onChange={update("host")} placeholder="for example 192.0.2.10" /></label>
            )}
            <label style={label}>Port<input style={styles?.formSelect} value={form.port} onChange={update("port")} inputMode="numeric" /></label>
            {form.engine === "postgresql" && (
              <label style={label}>Database<input style={styles?.formSelect} value={form.database} onChange={update("database")} placeholder="the application's database, for example django" autoComplete="off" /></label>
            )}
            <label style={label}>Monitoring account (cannot change data)<input style={styles?.formSelect} value={form.user} onChange={update("user")} autoComplete="off" /></label>
            <label style={label}>Password<input style={styles?.formSelect} type="password" value={form.password} onChange={update("password")} autoComplete="new-password" placeholder={editing ? "leave empty to keep the current password" : ""} /></label>
          </div>
          <div style={{ padding: "0 12px 14px", color: "#A4AAB3", fontSize: "12px", lineHeight: 1.6 }}>
            {form.direction === "pull"
              ? `RunShore tests the connection from inside its cluster${form.engine === "postgresql" ? " over TLS (a database without TLS is refused)" : ""}, checks the account cannot change data, then registers it with PMM (query examples off, so real values are not kept).${form.engine === "postgresql" ? " The account needs LOGIN and pg_monitor only." : ""}`
              : "RunShore creates a customer agent pack. The customer runs one command on the database host; the agent connects out to RunShore over HTTPS. Their database port is never opened."}
          </div>
          <div style={{ padding: "10px 12px", borderTop: "1px solid #313742", display: "flex", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
            {formError && <span style={{ color: "#F28B82", fontSize: "12px" }}>{formError}</span>}
            <span style={{ flex: 1 }} />
            <button type="button" style={{ ...btn, opacity: 0.6 }} title="Arrives with the backend update" onClick={() => setFormError("Find databases on this host arrives with the backend update.")}>Find databases on this host</button>
            {editing && <button type="button" style={btn} onClick={cancelEdit}>Cancel</button>}
            <button type="button" style={busy === "Save" ? btnWorking : btnMain} disabled={Boolean(busy)} onClick={save}>{busy === "Save" ? "Saving..." : editing ? "Save changes" : "Save"}</button>
          </div>
        </section>)}
    </div>
  );
}
RS_EOF_FILE
  cat > "$WORK/new/ObsRegistration.jsx" <<'RS_EOF_FILE'
// runshore-registration-v1: the common observability Registration panel.
// One database can be registered with many observability tools; the user chooses which.
// Used by every workspace's database table:
//   RegistrationCell   -- one chip per tool on a database row (state at a glance).
//   RegistrationDrawer -- tick the tools for one database (or several, in bulk) and Apply.
// Apply registers the ticked tools and unregisters the unticked ones (single database),
// or registers the ticked tools on every selected database (bulk). Each tool reports its
// own result, so one failure never hides the others.
// runshore-tool-guard-v1: a tool must be running before a database is registered with it.
// A stopped tool's box is greyed out and the row offers to start it; Stop is offered only
// when no database uses the tool (Stop removes the tool's deployment). The caller supplies `execute`,
// which knows how each workspace registers; this file only decides what to run.
import { useState } from "react";
import { OBS_TOOLS, toolAvailability } from "./obsTools";

const TONE = {
  registered: { bg: "#12261E", fg: "#56D364", border: "#1F5133", dot: "●", text: "Registered" },
  not_registered: { bg: "#22252F", fg: "#C9CED5", border: "#484F5A", dot: "○", text: "Not registered" },
  failed: { bg: "#2D1517", fg: "#F28B82", border: "#6B2C2F", dot: "●", text: "Failed" },
  unknown: { bg: "#1F2A3A", fg: "#79B8FF", border: "#2E4A66", dot: "…", text: "Checking" },
  unavailable: { bg: "#1B1F27", fg: "#6B7280", border: "#313742", dot: "–", text: "Not available" },
  stopped: { bg: "#2D2410", fg: "#E3B341", border: "#5C4813", dot: "■", text: "Tool stopped" },
};

const chip = (t) => ({
  display: "inline-flex", alignItems: "center", gap: "5px", padding: "2px 8px", borderRadius: "10px",
  fontSize: "12px", whiteSpace: "nowrap", background: t.bg, color: t.fg, border: `1px solid ${t.border}`,
});
const btn = {
  height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A",
  background: "#272C36", color: "#E3E7EC", fontSize: "12px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)",
};
const btnMain = { ...btn, background: "#246B52", borderColor: "#347D63", color: "#FFFFFF" };
const btnStop = { ...btn, background: "#383C40", borderColor: "#C66A6A", color: "#F0B1B1" }; // runshore-consistent-demo-v1: stop-type

// stateKey maps a tool's state (from the caller) and availability to a TONE key.
function stateKey(state, avail) {
  if (!avail.ok) return "unavailable";
  const s = state?.status || "unknown";
  if (s === "not_supported") return "unavailable";
  return TONE[s] ? s : "unknown";
}

// whereText: local (RunShore Kubernetes / cloud) or remote (customer host).
function whereText(db) {
  if (!db) return "";
  if (db.deployed || String(db.owner || "").toLowerCase() === "runshore") {
    const w = String(db.where || "kubernetes").toLowerCase();
    return ["aws", "azure", "gcp"].includes(w) ? `RunShore · ${w.toUpperCase()} (cloud)` : `RunShore · Kubernetes (local)`;
  }
  return `customer · ${db.location === "this" ? "this machine" : `${db.host || "?"}:${db.port || "?"}`} (remote)`;
}

// RegistrationCell: the chips for one database row. Clicking opens the drawer.
export function RegistrationCell({ db, states, isCustomer, onOpen, disabled, toolRunning }) {
  const registered = OBS_TOOLS.filter((t) => states?.[t.id]?.status === "registered").length;
  const usable = OBS_TOOLS.filter((t) => toolAvailability(t, db, isCustomer).ok).length;
  return (
    <button
      type="button"
      onClick={onOpen}
      disabled={disabled}
      title={`${registered} of ${usable} available tools registered. Select to choose tools.`}
      style={{ display: "flex", alignItems: "center", gap: "6px", flexWrap: "wrap", background: "transparent", border: "1px dashed transparent", borderRadius: "6px", padding: "3px", cursor: disabled ? "default" : "pointer" }}
      onMouseEnter={(e) => { if (!disabled) e.currentTarget.style.borderColor = "#484F5A"; }}
      onMouseLeave={(e) => { e.currentTarget.style.borderColor = "transparent"; }}
    >
      {OBS_TOOLS.map((tool) => {
        const avail = toolAvailability(tool, db, isCustomer);
        const key = stateKey(states?.[tool.id], avail);
        const t = TONE[key !== "registered" && avail.ok && toolRunning && toolRunning(tool.id) === false ? "stopped" : key];
        return (
          <span key={tool.id} style={chip(t)} title={avail.ok ? (states?.[tool.id]?.reason || t.text) : avail.reason}>
            <span aria-hidden="true">{t.dot}</span>{tool.label}
          </span>
        );
      })}
      <span style={{ color: "#79B8FF", fontSize: "12px", marginLeft: "2px" }}>Manage ›</span>
    </button>
  );
}

// RegistrationDrawer: choose tools for one or more databases, then Apply.
//   dbs        -- databases to act on (one = full control, several = bulk register)
//   statesFor  -- (db) => { toolId: { status, reason } }
//   execute    -- async (db, tool, action) => { ok, message, lines }   action: Test | Register | Unregister
//   onDone     -- called after Apply / Test finished (reload the table)
export function RegistrationDrawer({ styles, dbs, statesFor, isCustomer, execute, onDone, onClose, onBusy, toolRunning, toolInUse, onToolAction }) {
  const single = dbs.length === 1;
  const [ticks, setTicks] = useState(() => Object.fromEntries(OBS_TOOLS.map((t) => [
    t.id,
    single ? statesFor(dbs[0])?.[t.id]?.status === "registered" : false,
  ])));
  const [running, setRunning] = useState("");
  const [results, setResults] = useState([]);
  const [confirm, setConfirm] = useState(""); // "Start pmm" / "Stop pmm" while asking
  const runningOf = (id) => (toolRunning ? toolRunning(id) : null); // true / false / null (unknown)

  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};

  // usableFor: is the tool usable on at least one selected database?
  const usableFor = (tool) => dbs.some((db) => toolAvailability(tool, db, isCustomer).ok);

  // plan lists what Apply will do.
  const plan = [];
  for (const db of dbs) {
    const st = statesFor(db) || {};
    for (const tool of OBS_TOOLS) {
      if (!toolAvailability(tool, db, isCustomer).ok) continue;
      const isReg = st[tool.id]?.status === "registered";
      if (ticks[tool.id] && !isReg && runningOf(tool.id) !== false) plan.push({ db, tool, action: "Register" });
      if (single && !ticks[tool.id] && isReg) plan.push({ db, tool, action: "Unregister" });
    }
  }

  const runSteps = async (steps) => {
    setRunning(steps.length === 1 && steps[0].action === "Test" ? `Test ${steps[0].tool.id}` : "apply");
    onBusy && onBusy(true);
    setResults(steps.map((s) => ({ ...s, state: "waiting", message: "" })));
    for (const [i, s] of steps.entries()) {
      setResults((r) => r.map((x, j) => (j === i ? { ...x, state: "running" } : x)));
      let res;
      try {
        res = await execute(s.db, s.tool, s.action);
      } catch (error) {
        res = { ok: false, message: error instanceof Error ? error.message : String(error) };
      }
      const done = res;
      setResults((r) => r.map((x, j) => (j === i ? { ...x, state: done.ok ? "ok" : "failed", message: done.message || "", lines: done.lines || [] } : x)));
    }
    setRunning("");
    onBusy && onBusy(false);
    onDone && (await onDone());
  };

  // runTool starts or stops one tool, then reloads.
  const runTool = async (tool, action) => {
    setConfirm("");
    setRunning(`${action} ${tool.id}`);
    onBusy && onBusy(true);
    const line = { db: { name: "local Kubernetes" }, tool, action, state: "running", message: "" };
    setResults([line]);
    let res;
    try {
      res = await onToolAction(tool, action);
    } catch (error) {
      res = { ok: false, message: error instanceof Error ? error.message : String(error) };
    }
    setResults([{ ...line, state: res.ok ? "ok" : "failed", message: res.message || "" }]);
    setRunning("");
    onBusy && onBusy(false);
    onDone && (await onDone());
  };

  const heading = single ? `Registration · ${dbs[0].name} · ${whereText(dbs[0])}` : `Registration · ${dbs.length} databases`;
  const resultColour = { waiting: "#A4AAB3", running: "#79B8FF", ok: "#56D364", failed: "#F28B82" };
  const resultText = { waiting: "Waiting", running: "Running…", ok: "Done", failed: "Failed" };

  return (
    <section style={{ ...panel, borderColor: "#2E4A66" }} aria-label={heading}>
      <div style={{ ...header, justifyContent: "space-between", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
        <div style={{ display: "flex", flexDirection: "column", gap: "2px" }}>
          <h3 style={title}>{heading}</h3>
          <span style={{ color: "#A4AAB3", fontSize: "12px" }}>
            {single ? "Tick the observability tools this database should report to, then Apply." : `Tick the tools to register on: ${dbs.map((d) => d.name).join(", ")}.`}
          </span>
        </div>
        <button type="button" style={btn} disabled={Boolean(running)} onClick={onClose}>✕ Close</button>
      </div>

      <div style={{ padding: "10px 12px", display: "grid", gap: "8px" }}>
        {OBS_TOOLS.map((tool) => {
          const usable = usableFor(tool);
          const st = single ? statesFor(dbs[0])?.[tool.id] : null;
          const avail = single ? toolAvailability(tool, dbs[0], isCustomer) : { ok: usable, reason: usable ? "" : `${tool.label} is not available for the selected databases.` };
          const t = TONE[single ? stateKey(st, avail) : usable ? "not_registered" : "unavailable"];
          const isRunning = runningOf(tool.id);
          const stopped = usable && isRunning === false;
          const canStop = usable && isRunning === true && onToolAction && !(toolInUse && toolInUse(tool.id));
          return (
            <div key={tool.id} style={{ display: "flex", alignItems: "center", gap: "12px", padding: "8px 10px", border: "1px solid #313742", borderRadius: "6px", background: ticks[tool.id] ? "#1B2433" : "#1B1F27", opacity: usable ? 1 : 0.6 }}>
              <label style={{ display: "flex", alignItems: "center", gap: "8px", minWidth: "150px", cursor: usable ? "pointer" : "not-allowed", color: "#E3E7EC", fontSize: "12px", fontWeight: 600 }}>
                <input
                  type="checkbox"
                  checked={Boolean(ticks[tool.id]) && usable && !stopped}
                  disabled={!usable || stopped || Boolean(running)}
                  title={stopped ? `Start ${tool.label} first.` : undefined}
                  onChange={(e) => setTicks((cur) => ({ ...cur, [tool.id]: e.target.checked }))}
                />
                {tool.label}
              </label>
              {single && <span style={chip(t)}><span aria-hidden="true">{t.dot}</span>{t.text}</span>}
              {usable && isRunning !== null && (
                <span style={chip(isRunning ? TONE.registered : TONE.stopped)} title="Is the tool itself running on local Kubernetes?">{isRunning ? "Running" : "Stopped"}</span>
              )}
              <span style={{ color: "#A4AAB3", fontSize: "12px", flex: 1 }}>
                {!avail.ok ? avail.reason
                  : confirm === `Start ${tool.id}` ? `Start ${tool.label} on local Kubernetes? Output appears in the Activity log.`
                  : confirm === `Stop ${tool.id}` ? `Stop removes the ${tool.label} deployment (DESTROY). No database is registered with it.`
                  : stopped ? `${tool.label} is stopped. Start ${tool.label}?`
                  : (st?.reason || "")}
              </span>
              {(confirm === `Start ${tool.id}` || confirm === `Stop ${tool.id}`) ? (
                <>
                  <button type="button" style={confirm.startsWith("Stop") ? btnStop : btnMain} disabled={Boolean(running)} onClick={() => runTool(tool, confirm.split(" ")[0])}>Yes, {confirm.split(" ")[0].toLowerCase()}</button>
                  <button type="button" style={btn} disabled={Boolean(running)} onClick={() => setConfirm("")}>Cancel</button>
                </>
              ) : stopped && onToolAction ? (
                <button type="button" style={btnMain} disabled={Boolean(running)} onClick={() => setConfirm(`Start ${tool.id}`)}>
                  {running === `Start ${tool.id}` ? "Starting…" : `Start ${tool.label}`}
                </button>
              ) : canStop ? (
                <button type="button" style={btnStop} disabled={Boolean(running)} onClick={() => setConfirm(`Stop ${tool.id}`)}>
                  {running === `Stop ${tool.id}` ? "Stopping…" : "Stop"}
                </button>
              ) : null}
              {single && avail.ok && !stopped && (
                <button type="button" style={btn} disabled={Boolean(running)} onClick={() => runSteps([{ db: dbs[0], tool, action: "Test" }])}>
                  {running === `Test ${tool.id}` ? "Testing…" : "Test"}
                </button>
              )}
            </div>
          );
        })}

        <div style={{ display: "flex", alignItems: "center", gap: "12px", flexWrap: "wrap", marginTop: "4px" }}>
          <button type="button" style={plan.length && !running ? btnMain : { ...btnMain, opacity: 0.5, cursor: "not-allowed" }} disabled={!plan.length || Boolean(running)} onClick={() => runSteps(plan)}>
            {running === "apply" ? "Applying…" : `Apply${plan.length ? ` (${plan.length})` : ""}`}
          </button>
          <span style={{ color: "#A4AAB3", fontSize: "12px" }}>
            {plan.length
              ? plan.map((p) => `${p.action} ${p.tool.label}${single ? "" : ` on ${p.db.name}`}`).join(" · ")
              : "Nothing to change."}
          </span>
        </div>

        {results.length > 0 && (
          <div style={{ marginTop: "4px", padding: "8px 10px", border: "1px solid #313742", borderRadius: "6px", fontFamily: "var(--font-mono, monospace)", fontSize: "12px", lineHeight: 1.8 }}>
            {results.map((r, i) => (
              <div key={i}>
                <span style={{ color: resultColour[r.state] }}>{resultText[r.state]}</span>{"  "}
                {r.action} {r.tool.label} · {r.db.name}
                {r.message ? <span style={{ color: "#C9CED5" }}>{"  "}{r.message}</span> : null}
                {(r.lines || []).map((line, k) => (
                  <div key={k} style={{ paddingLeft: "16px" }}>
                    <span style={{ color: line.status === "PASS" ? "#56D364" : line.status === "WARN" ? "#E3B341" : "#F28B82" }}>{line.status}</span>{"  "}{line.text}
                  </div>
                ))}
              </div>
            ))}
          </div>
        )}
      </div>
    </section>
  );
}
RS_EOF_FILE
  cat > "$WORK/new/InhouseImportPanel.jsx" <<'RS_EOF_FILE'
// runshore-workspace-remap-v1: INHOUSE > Customer dump import.
// INHOUSE takes a database dump supplied by the customer and restores it into a
// RunShore-owned database. The customer's version may differ from what RunShore runs,
// so the operator chooses the target engine version; a newer target means the restore
// also upgrades. Downgrades are refused.
//
// This screen reads only the first 64 KB of the chosen file, in the browser, to detect
// the engine and source version. Nothing is uploaded until the INHOUSE restore endpoint
// exists (planned step 4); until then Restore is disabled and says why.
import { useEffect, useMemo, useState } from "react";
import { BACKEND_ORIGIN } from "../../services/hosts";
import { dbContext } from "../observe/dbContext";
import { ENGINE_VERSIONS, compareVersions, detectDump, nearestSupported } from "./dumpVersions";

const STEPS = [
  { id: "upload", label: "Dump file", desc: "Choose the customer's dump" },
  { id: "version", label: "Versions", desc: "Source detected, target chosen" },
  { id: "restore", label: "Restore", desc: "Into a RunShore database" },
  { id: "upgrade", label: "Upgrade check", desc: "When target is newer" },
  { id: "compare", label: "Compare", desc: "Copy vs customer database (AI)" },
];

const ACCENT = { bg: "#1F2A3A", border: "#2E4A66", fg: "#79B8FF" };
const btn = { height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A", background: "#272C36", color: "#E3E7EC", fontSize: "12px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)" };
const btnMain = { ...btn, background: "#246B52", borderColor: "#347D63", color: "#FFFFFF" };
const field = { height: "30px", padding: "0 8px", borderRadius: "4px", border: "1px solid #484F5A", background: "#1B1F27", color: "#E3E7EC", fontSize: "12px", fontFamily: "var(--font-sans)" };
const label = { display: "block", color: "#A4AAB3", fontSize: "12px", marginBottom: "4px", letterSpacing: "0.04em" };

function pill(tone) {
  const t = {
    ok: { background: "#12261E", color: "#56D364", border: "#1F5133" },
    warn: { background: "#2D2410", color: "#E3B341", border: "#5C4813" },
    bad: { background: "#2D1517", color: "#F28B82", border: "#6B2C2F" },
    info: { background: "#1F2A3A", color: "#79B8FF", border: "#2E4A66" },
  }[tone] || { background: "#22252F", color: "#A4AAB3", border: "#313742" };
  return { display: "inline-block", padding: "2px 8px", borderRadius: "10px", fontSize: "12px", background: t.background, color: t.color, border: `1px solid ${t.border}` };
}

export default function InhouseImportPanel({ styles }) {
  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};

  const [file, setFile] = useState(null);
  const [detected, setDetected] = useState(null);
  const [engine, setEngine] = useState("mysql");
  const [source, setSource] = useState("");
  const [target, setTarget] = useState("");
  const [name, setName] = useState("");
  // runshore-registration-v1: the customer database this dump came from, so the restored copy
  // can be compared with it (observability metrics, reported by Ask AI).
  const [customerDbs, setCustomerDbs] = useState([]);
  const [sourceDb, setSourceDb] = useState("");
  useEffect(() => {
    let gone = false;
    fetch(`${BACKEND_ORIGIN}/api/v1/observe/customer-databases`)
      .then((r) => (r.ok ? r.json() : { databases: [] }))
      .then((d) => { if (!gone) setCustomerDbs((Array.isArray(d.databases) ? d.databases : []).filter((db) => dbContext(db) === "LIVE")); })
      .catch(() => { if (!gone) setCustomerDbs([]); });
    return () => { gone = true; };
  }, []);

  const versions = ENGINE_VERSIONS[engine]?.versions || [];

  const onFile = async (event) => {
    const f = event.target.files && event.target.files[0];
    setFile(f || null);
    setDetected(null);
    if (!f) return;
    const bytes = new Uint8Array(await f.slice(0, 65536).arrayBuffer());
    const d = detectDump(bytes);
    setDetected(d);
    if (d.engine) setEngine(d.engine);
    const eng = d.engine || engine;
    const src = d.version ? nearestSupported(eng, d.version) : "";
    setSource(src);
    setTarget(src || "");
    if (!name) setName(f.name.replace(/\.(sql|dump|archive|dmp|gz)+$/gi, "").replace(/[^a-z0-9-]+/gi, "-").toLowerCase().slice(0, 40));
  };

  const plan = useMemo(() => {
    if (!source || !target) return { tone: "info", text: "Choose the source and target versions." };
    const c = compareVersions(target, source);
    if (c < 0) return { tone: "bad", text: `Downgrade ${source} → ${target} is not supported. Choose ${source} or newer.` };
    if (c > 0) return { tone: "warn", text: `Upgrade ${source} → ${target}. RunShore restores into ${ENGINE_VERSIONS[engine].label} ${target} and runs the engine's upgrade checks.` };
    return { tone: "ok", text: `Same version (${target}). Straight restore, no upgrade.` };
  }, [engine, source, target]);

  const stepState = {
    upload: file ? "done" : "todo",
    version: file && source && target && plan.tone !== "bad" ? "done" : "todo",
    restore: "pending",
    upgrade: plan.tone === "warn" ? "pending" : source && target && plan.tone === "ok" ? "skip" : "todo",
    compare: sourceDb ? "pending" : "todo",
  };

  return (
    <div style={{ display: "flex", gap: "24px", alignItems: "stretch", width: "100%", padding: "0 11px", boxSizing: "border-box", minWidth: 0 }}>
      <nav aria-label="INHOUSE menu" style={{ flex: "0 0 220px", width: "220px", minWidth: "190px", maxWidth: "240px", display: "flex", flexDirection: "column", gap: "6px" }}>
        <div style={{ fontSize: "12px", letterSpacing: "0.08em", textTransform: "uppercase", color: ACCENT.fg, padding: "0 4px 4px" }}>INHOUSE · Dump import</div>
        {STEPS.map((s, i) => {
          const st = stepState[s.id];
          return (
            <div key={s.id} style={{ padding: "9px 12px", borderRadius: "6px", border: `1px solid ${st === "done" ? ACCENT.border : "#313742"}`, background: st === "done" ? ACCENT.bg : "#22252F", fontSize: "12px" }}>
              <div style={{ fontWeight: 600, textTransform: "uppercase", letterSpacing: "0.06em", color: st === "done" ? ACCENT.fg : "#E3E7EC" }}>
                {i + 1} · {s.label} {st === "done" ? "✓" : ""}
              </div>
              <div style={{ color: "#A4AAB3", marginTop: "2px" }}>{st === "skip" ? "Not needed" : s.desc}</div>
            </div>
          );
        })}
        <div style={{ marginTop: "8px", padding: "8px 10px", border: "1px solid #313742", borderRadius: "6px", color: "#A4AAB3", fontSize: "12px", lineHeight: 1.6 }}>
          Customer-supplied dumps are restored into RunShore-owned databases. The customer's own database is never touched.
        </div>
      </nav>

      <div style={{ flex: "1 1 0", minWidth: 0, display: "flex", flexDirection: "column", gap: "16px" }}>
        <section style={panel}>
          <div style={header}>
            <h3 style={title}>Customer dump import</h3>
            <span style={{ color: "#A4AAB3", fontSize: "12px" }}>The file is read locally to detect its version. Nothing is uploaded yet.</span>
          </div>
          <div style={{ padding: "14px 12px", display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(220px, 1fr))", gap: "14px", alignItems: "end" }}>
            <div style={{ gridColumn: "1 / -1" }}>
              <span style={label}>1 · DUMP FILE</span>
              <input type="file" onChange={onFile} style={{ ...field, height: "auto", padding: "6px 8px", width: "100%", boxSizing: "border-box" }} />
              {file && (
                <div style={{ marginTop: "6px", color: "#C9CED5", fontSize: "12px" }}>
                  {file.name} · {(file.size / 1048576).toFixed(1)} MB{detected ? ` · ${detected.note}` : ""}
                </div>
              )}
            </div>
            <label>
              <span style={label}>ENGINE</span>
              <select style={{ ...field, width: "100%" }} value={engine} onChange={(e) => { setEngine(e.target.value); setSource(""); setTarget(""); }}>
                {Object.entries(ENGINE_VERSIONS).map(([id, e]) => <option key={id} value={id}>{e.label}</option>)}
              </select>
            </label>
            <label>
              <span style={label}>2 · SOURCE VERSION (customer)</span>
              <select style={{ ...field, width: "100%" }} value={source} onChange={(e) => { setSource(e.target.value); if (!target) setTarget(e.target.value); }}>
                <option value="">Choose…</option>
                {versions.map((v) => <option key={v} value={v}>{v}</option>)}
              </select>
            </label>
            <label>
              <span style={label}>TARGET VERSION (RunShore)</span>
              <select style={{ ...field, width: "100%" }} value={target} onChange={(e) => setTarget(e.target.value)}>
                <option value="">Choose…</option>
                {versions.map((v) => <option key={v} value={v}>{v}</option>)}
              </select>
            </label>
            <label>
              <span style={label}>SOURCE CUSTOMER DATABASE (for comparison)</span>
              <select style={{ ...field, width: "100%" }} value={sourceDb} onChange={(e) => {
                const v = e.target.value;
                setSourceDb(v);
                const db = customerDbs.find((x) => x.name === v);
                if (db && ENGINE_VERSIONS[db.engine]) setEngine(db.engine);
                if (v && !name) setName(`${v}-copy`);
              }}>
                <option value="">{customerDbs.length ? "Choose… (optional)" : "No customer databases linked"}</option>
                {customerDbs.map((db) => <option key={db.name} value={db.name}>{db.customer} / {db.name} ({db.engine})</option>)}
              </select>
            </label>
            <label>
              <span style={label}>RUNSHORE DATABASE NAME</span>
              <input style={{ ...field, width: "100%", boxSizing: "border-box" }} value={name} onChange={(e) => setName(e.target.value)} placeholder="e.g. acme-mysql-import" />
            </label>
            <div style={{ gridColumn: "1 / -1", display: "flex", alignItems: "center", gap: "12px", flexWrap: "wrap" }}>
              <span style={pill(plan.tone)}>{plan.text}</span>
            </div>
            <div style={{ gridColumn: "1 / -1", display: "flex", alignItems: "center", gap: "12px" }}>
              <button type="button" style={{ ...btnMain, opacity: 0.5, cursor: "not-allowed" }} disabled title="Needs the INHOUSE restore endpoint (planned step 4).">
                3 · Restore into RunShore
              </button>
              <span style={{ color: "#A4AAB3", fontSize: "12px" }}>Accepted formats: {ENGINE_VERSIONS[engine].dump}. Restore arrives with the backend update (step 4).</span>
            </div>
          </div>
        </section>

        <section style={panel}>
          <div style={header}>
            <h3 style={title}>Imported databases</h3>
            <span style={{ color: "#A4AAB3", fontSize: "12px" }}>Restored customer dumps, with source and target version</span>
          </div>
          <div style={{ padding: "14px 12px", color: "#A4AAB3", fontSize: "12px" }}>
            No imported databases yet.
          </div>
        </section>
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
read -r -p "Apply the consistent DEMO layout and button scheme? (Type y and Enter. Do not paste other commands while this waits.) " ans
[ "$ans" = "y" ] || { echo "Cancelled. Nothing changed."; exit 0; }

step "3. Backup"
run mkdir -p "$BACKUP/src"
for e in "${FILES[@]}"; do
  IFS='|' read -r p b a <<<"$e"
  [ "$b" = "-" ] && continue
  run mkdir -p "$BACKUP/src/$(dirname "$p")"
  run cp -p "$SRC/$p" "$BACKUP/src/$p"
done
{ echo "Created: $(date '+%Y-%m-%d %H:%M:%S %z')"; echo "Script: runshore-v2-consistent-demo-v1.sh"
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
echo "  http://127.0.0.1:5173/?mode=demo&view=connect   every DEMO page: Deployments | page + tabs | Platform Status"
echo
echo "Rollback:"
echo "  cp -Rp \"$BACKUP/src/\" \"$SRC/\""
echo
echo "RESULT: consistent DEMO layout applied, build OK. Nothing committed."
