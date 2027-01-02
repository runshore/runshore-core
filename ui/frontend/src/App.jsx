import { useState, useEffect, useRef, useCallback, cloneElement, isValidElement } from 'react';
import usePipeline from './hooks/usePipeline';
import { getDatabaseWorkloadStatus } from './context/platformReducer';
import useConnectionInfo from './hooks/useConnectionInfo';
import PipelineModal from './components/PipelineModal';
import PlatformStatusPanel from './components/PlatformStatusPanel';
import ClientAppsTab from './components/ClientAppsTab'; // runshore-apps-panel
import CollapsibleSection from './components/shared/CollapsibleSection';
import DiscoveryPanel, { OpsActions } from './components/DiscoveryPanel'; // runshore-ops-actions
import OperationsConsoleModal from "./components/OperationsConsoleModal";
import DatabaseOperationsPanel from './components/DatabaseOperationsPanel';
import ObservabilityOperationsPanel from './components/ObservabilityOperationsPanel';
 import ConnectionInfoPanel from "./components/ConnectionInfoPanel";
import AdminCredentialsPanel from "./components/AdminCredentialsPanel";
import ObserveWorkspace from "./components/observe/ObserveWorkspace"; // dbplat-observe-mode
import DemoExperience from "./components/observe/DemoExperience";
import PlatformGate from "./components/shared/PlatformGate"; // runshore-platform-gate-v1
import usePlatformState from "./hooks/usePlatformState"; // runshore-platform-gate-v1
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
import { SIDE_WIDTH, PLATFORM_WIDTH, PLATFORM_GRID, RIGHT_COLUMN, THREE_COLUMNS } from "./components/shared/layout";
import { displayName } from "./components/shared/displayText"; // runshore-sentence-case: top row
import { runTeiAction, teiToggleView, fetchTeiService } from "./components/teiControl"; // r5 phase 10: Ask AI search on/off


const styles = {
  consoleApp: { backgroundColor: '#181C24', color: '#EBEEF1', fontFamily: 'var(--font-sans)', fontSize: '11px', fontWeight: 400, lineHeight: 1.45, minHeight: '100vh', padding: '20px', boxSizing: 'border-box', textAlign: 'left', position: 'relative' },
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
  titleText: { fontSize: '13px', margin: '0 0 4px 0', fontWeight: 700, color: '#EBEEF1', textAlign: 'center', textTransform: 'none', letterSpacing: '0.01em' },
  subtitleText: { fontSize: '11px', margin: '0 0 10px 0', color: '#A1A7AF', textAlign: 'center', fontWeight: 400 },
  ribbon: { display: 'flex', flexWrap: 'wrap', gap: '8px', backgroundColor: '#22252F', border: '1px solid #313742', padding: '7px 12px', borderRadius: '6px', marginBottom: '10px', justifyContent: 'center' },
  badge: { fontSize: '11px', fontFamily: 'var(--font-sans)', fontWeight: 400, backgroundColor: '#262B34', padding: '4px 9px', borderRadius: '4px', border: '1px solid #39404B', color: '#B3B8BE' },
  scopeBar: { display: 'flex', gap: '18px', alignItems: 'center', fontSize: '11px', fontFamily: 'var(--font-sans)', fontWeight: 400, color: '#AFB4BC', marginBottom: '10px', justifyContent: 'center' },
  radioLabel: { display: 'flex', alignItems: 'center', gap: '6px', cursor: 'pointer', color: '#F9FAFB' },
  panel: { backgroundColor: '#22252F', border: '1px solid #313742', borderRadius: '6px', overflow: 'hidden', display: 'flex', flexDirection: 'column', height: 'auto' },
  panelHeader: { backgroundColor: '#293342', borderTop: '1px solid #46515F', borderBottom: '1px solid #39404B', padding: '8px 12px', height: '42px', minHeight: '42px', boxSizing: 'border-box', display: 'flex', justifyContent: 'space-between', alignItems: 'center' },
  panelTitle: { fontSize: '13px', fontFamily: 'var(--font-sans)', letterSpacing: '0.01em', color: '#F3F6FA', margin: 0, fontWeight: 700 },
  panelBody: { padding: '12px', flexGrow: 1, display: 'flex', flexDirection: 'column' },
  listStack: { display: 'flex', flexDirection: 'column', gap: '10px' },
  listRow: { display: 'flex', justifyContent: 'space-between', gap: '8px', fontSize: '11px', fontWeight: 400, borderBottom: '1px solid #333A43', paddingBottom: '5px' },
  listValue: { fontSize: '11px', fontWeight: 500 },
  formGroup: { marginBottom: '10px' },
  formLabel: { display: 'block', fontSize: '11px', color: '#A8AEB6', margin: '0 0 5px 0', fontWeight: 500, textAlign: 'left' },
  formSelect: { width: '100%', boxSizing: 'border-box', backgroundColor: '#1C1F27', color: '#EBEEF1', border: '1px solid #3C434E', borderRadius: '4px', padding: '6px 9px', fontSize: '11px', fontWeight: 400, fontFamily: 'var(--font-sans)', outline: 'none', cursor: 'pointer' },
  btnDisabled: { opacity: 0.45, cursor: 'not-allowed', backgroundColor: '#484E56', color: '#A4AAB3' },
  btnPrimary: { width: '100%', boxSizing: 'border-box', fontFamily: 'var(--font-sans)', fontSize: '11px', fontWeight: 500, textTransform: 'none', padding: '8px 10px', borderRadius: '4px', border: '1px solid #48515D', cursor: 'pointer', backgroundColor: '#2D353F', color: '#E3E7EC', marginTop: 'auto' },
  btnDanger: { background: 'none', border: '1px solid #A85C62', color: '#D58E93', padding: '6px 12px', borderRadius: '4px', fontSize: '11px', fontWeight: 500, cursor: 'pointer', width: '100%' },
  btnRefresh: { background: '#272C36', border: '1px solid #484F5A', color: '#B5BAC2', padding: '4px 9px', borderRadius: '4px', fontSize: '11px', fontWeight: 500, fontFamily: 'var(--font-sans)', cursor: 'pointer' },
  tabNav: { display: 'flex', gap: '4px', marginBottom: '-1px', zIndex: 10, position: 'relative', justifyContent: 'center' },
  tabNavBtn: { backgroundColor: '#22252F', border: '1px solid #39404B', borderBottom: 'none', color: '#A9AFB7', padding: '7px 13px', fontSize: '11px', fontWeight: 400, borderRadius: '4px 4px 0 0', cursor: 'pointer', textTransform: 'uppercase' },
  tabNavBtnActive: { backgroundColor: '#2A2F3A', border: '1px solid #39404B', borderBottom: '2px solid #4B8DCC', color: '#EBEEF1', padding: '7px 13px', fontSize: '11px', fontWeight: 500, borderRadius: '4px 4px 0 0', cursor: 'pointer', textTransform: 'uppercase' },
  terminalBody: { backgroundColor: '#1C1F27', padding: '14px', fontFamily: '"SF Mono", "JetBrains Mono", "Fira Code", "Cascadia Code", Consolas, Menlo, monospace', fontSize: '11px', fontWeight: 400, flexGrow: 1, display: 'flex', flexDirection: 'column', justifyContent: 'space-between', minHeight: '380px', borderRadius: '4px', border: '1px solid #39404B' },
  terminalStream: { color: 'var(--color-text-primary, #F3F3F3)', paddingBottom: '12px', lineHeight: '1.6', textAlign: 'left', maxHeight: '340px', overflowY: 'auto' },
  containerLogBlock: { borderBottom: '1px solid #313742', paddingBottom: '8px', marginBottom: '8px', color: '#3B82F6', whiteSpace: 'nowrap' },
  modalOverlay: { position: 'fixed', top: 0, left: 0, right: 0, bottom: 0, backgroundColor: 'rgba(19, 22, 31, 0.85)', backdropFilter: 'blur(6px)', display: 'flex', justifyContent: 'center', alignItems: 'center', zIndex: 999 },
  modalWindow: { backgroundColor: '#22252F', border: '1px solid #3B82F6', borderRadius: '8px', width: '420px', overflow: 'hidden', boxShadow: '0 20px 25px -5px rgba(0, 0, 0, 0.5)' },
  modalBtnConfirm: { background: '#315F91', color: '#EAF2FA', border: '1px solid #698198', padding: '8px 16px', borderRadius: '4px', fontFamily: 'var(--font-sans)', fontWeight: 500, cursor: 'pointer', textTransform: 'none', fontSize: '11px' },
  modalBtnAbort: { background: '#292F39', color: '#B6BBC2', border: '1px solid #4D5661', padding: '8px 16px', borderRadius: '4px', fontFamily: 'var(--font-sans)', cursor: 'pointer', textTransform: 'none', fontSize: '11px', fontWeight: 400 },
  evidenceRow: { borderBottom: '1px solid #313742', paddingBottom: '8px', marginBottom: '10px', display: 'flex', justifyContent: 'space-between', alignItems: 'center' },
  evidenceLabel: { color: '#EBEEF1', fontSize: '11px', fontWeight: 500 },
  evidenceSub: { color: '#A8AEB6', fontSize: '11px', display: 'block', marginTop: '2px', fontWeight: 400 },
  evidenceDownloadBtn: { backgroundColor: '#313742', border: '1px solid #313742', color: '#3B82F6', padding: '4px 8px', borderRadius: '4px', cursor: 'pointer', fontSize: '11px', fontFamily: '"SF Mono", "JetBrains Mono", "Fira Code", "Cascadia Code", Consolas, Menlo, monospace' },
  reportCard: { backgroundColor: '#22252F', borderRadius: '4px', padding: '12px', borderLeft: '3px solid #3B82F6', marginBottom: '12px' },
  reportCardWarning: { backgroundColor: '#22252F', borderRadius: '4px', padding: '12px', borderLeft: '3px solid #F59E0B', marginBottom: '12px' },
  connectionInfoPanel: { backgroundColor: '#22252F', border: '1px solid #F59E0B', borderRadius: '6px', padding: '14px 16px', marginBottom: '10px', fontFamily: '"SF Mono", "JetBrains Mono", "Fira Code", "Cascadia Code", Consolas, Menlo, monospace' },
  connectionInfoBlock: { marginBottom: '12px', paddingBottom: '10px', borderBottom: '1px dashed #313742' },
  connectionInfoTitle: { fontSize: '13px', fontWeight: 700, color: '#E2B96E', marginBottom: '5px', letterSpacing: '0.035em' },
  connectionInfoRow: { display: 'flex', justifyContent: 'space-between', gap: '16px', fontSize: '11px', padding: '2px 0' },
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
    fontSize: '11px',
    fontFamily: 'var(--font-sans)',
    fontWeight: 500,
    textTransform: 'none',
    letterSpacing: '0.01em',
  },
  environmentHint: {
    color: '#A8AEB6',
    fontSize: '11px',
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
    fontSize: '11px',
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
    fontSize: '11px',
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
    fontSize: '11px',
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
  // runshore-feed-fill: the feed fills the space it gets and scrolls inside, so its header (Clear, Copy Log) stays visible
  panel: { ...styles.panel, display: 'flex', flexDirection: 'column' },
  panelBody: { ...(styles.panelBody || {}), flex: '1 1 0', minHeight: 0, display: 'flex', flexDirection: 'column' },
  terminalBody: { ...(styles.terminalBody || {}), flex: '1 1 0', minHeight: 0, display: 'flex', flexDirection: 'column' },
  terminalStream: { ...styles.terminalStream, maxHeight: 'none', flex: '1 1 0', minHeight: '280px', overflowY: 'auto' }, // runshore-demo-monitor-v1
};
const DEMO_OPS_TITLES = {
  connect: 'Deploy or destroy',
  workload: 'Workload',
  failover: 'Failover / PITR',
  assess: 'Recovery and PITR assessment',
};

import { confirmCloudDeploy } from "./components/shared/cloudDeployConfirm"; // runshore-cloud-deploy-confirm-v1
import { jobLines, restartQuestion } from "./components/shared/restartGuard"; // names running jobs before a restart

export default function App() {
  // dbplat-observe-mode: operating mode. Internal ids stay build/observe (URL ?mode=observe, API /api/v1/observe/):
  //   build   = "Platform Operations"  -- RunShore's own infrastructure (deploy, workload, assess, monitor, destroy)
  //   observe = "Customer Integration" -- customer databases, read-only (connect, discover, activity, assess, monitor)
  // Kept in the URL (?mode=observe&view=connect) so refresh and direct links keep it.
  const [appMode, setAppModeState] = useState(readAppMode);
  const [observeView, setObserveViewState] = useState(readObserveView);
  // Switching world keeps the same view where both worlds have it (Databases, Assess, ...);
  // a DEMO-only view switches to Databases in LIVE.
  const [adminCredentialsOpen, setAdminCredentialsOpen] = useState(false);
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
    selectedDBDeployState, // runshore-deploy-state-v1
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
    handleScopeChange,
    scopeSwitching,
    pendingScope,
  } = useScopeManagement({
    containerList,
    domainScope,
    refresh,
  });

  const [activeTab, setActiveTab] = useState("ACTIVITY");
  const [refreshTrigger] = useState(false);
  const [copyFeedback, setCopyFeedback] = useState(false);
   const [teardownCheckResult, setTeardownCheckResult] = useState(null);
  const [, setTeardownCheckLoading] = useState(false);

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
  const [teiBusy, setTeiBusy] = useState(null); // r5 phase 10: null, "on" or "off" while an action runs
  const [teiService, setTeiService] = useState("unknown"); // r5 phase 13: "on" | "off" | "unknown"
  const refreshTei = useCallback(async () => setTeiService(await fetchTeiService(BACKEND_ORIGIN)), []);
  useEffect(() => {
    const first = setTimeout(refreshTei, 0); // not called straight in the effect body (lint: set-state-in-effect)
    const timer = setInterval(refreshTei, 15000);
    return () => { clearTimeout(first); clearInterval(timer); };
  }, [refreshTei]);
  const [restartNotice, setRestartNotice] = useState("");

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
  // runshore-platform-gate-v1: the selected scope's platform must answer before any workspace action.
  const platformState = usePlatformState(domainScope, environmentAction);
  const [, setEnvironmentMessage] = useState(null);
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

    // runshore-cloud-deploy-confirm-v1: type the cloud's name before deploying on AWS, Azure or GCP
    if (action === "deploy" && !confirmCloudDeploy(domainScope, "Deploy the platform")) {
      return;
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

        let statusData;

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
        setRestartNotice("RunShore is back online. Reloading the application…");
        window.location.reload();
        return;
      }
      await sleep(1000);
    }
    await loadScopeData();
    setResettingStack(false);
    setRestartNotice(
      "Restart is taking longer than expected. RunShore could not be confirmed back online; refresh the page once its services are ready."
    );
  };

  const handleResetStack = async () => {
    // Name the running jobs before asking: a restart cuts them off.
    let jobs = [];
    let jobsNote = "";
    try {
      const response = await fetch(`${BACKEND_ORIGIN}/api/v1/admin/running-jobs`, {
        signal: AbortSignal.timeout(5000),
      });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      jobs = (await response.json()).jobs || [];
    } catch {
      jobsNote = "RunShore could not check whether a job is running.\n\n";
    }
    if (!window.confirm(restartQuestion(jobs, jobsNote))) return;

    setResettingStack(true);
    setRestartNotice(
      "Restarting RunShore — please wait. The proxy, backend and frontend are restarting; this page will reload automatically when they are ready."
    );

    let stillRunning = false;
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
          {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ confirmed_jobs: jobs.map((job) => job.id) }),
            signal: controller.signal,
          }
        );
        data = await response.json();
        if (response.status === 409) {
          // A job started after the question was asked. Nothing was restarted.
          stillRunning = true;
          setResettingStack(false);
          setRestartNotice("");
          window.alert(
            `RunShore was not restarted, because a job started in the meantime:\n\n${jobLines(data.jobs || [])}\n\nClick Restart App again to decide.`
          );
          return;
        }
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
      if (!stillRunning) {
        setActiveTab("ACTIVITY");
        // Keep the button disabled and the on-screen notice visible while the
        // backend and frontend restart. A successful recovery reloads the page;
        // the timeout path above restores the button and leaves a warning.
        waitForStackThenReload().catch((error) => {
          setResettingStack(false);
          setRestartNotice(
            `Restart was requested, but the automatic recovery check failed: ${error instanceof Error ? error.message : String(error)}. Refresh the page when services are ready.`
          );
        });
      }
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
  useContainersTab({
    styles,
    domainScope,
    containerList,
  });
   return (
    <main className="runshore-refined-ui" style={styles.consoleApp}>
      <style data-runshore-typography="v3">{`
        /* One interface font for the whole page (styles/tokens.css, which defined it, is not imported). */
        :root { --font-sans: "Helvetica Neue", Helvetica, Arial, sans-serif; }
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
        .runshore-refined-ui [style*="font-weight: 500"] { font-weight: 500 !important; }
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
        .runshore-refined-ui .runshore-btn-row { display: flex; gap: 6px; width: ${PLATFORM_WIDTH}px; }
        .runshore-refined-ui .runshore-btn-row button { flex: 1 1 0; min-width: 0 !important; padding-left: 8px !important; padding-right: 8px !important; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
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

      {restartNotice && (
        <div
          role="status"
          aria-live="polite"
          style={{
            position: "fixed",
            top: "14px",
            left: "50%",
            transform: "translateX(-50%)",
            zIndex: 2000,
            width: "min(560px, calc(100vw - 32px))",
            boxSizing: "border-box",
            display: "flex",
            alignItems: "center",
            justifyContent: "space-between",
            gap: "12px",
            padding: "12px 16px",
            border: "1px solid #B7791F",
            borderRadius: "6px",
            background: "#302819",
            color: "#FDE68A",
            boxShadow: "0 8px 24px rgba(0, 0, 0, 0.4)",
            fontSize: "12px",
          }}
        >
          <span>{restartNotice}</span>
          {!resettingStack && (
            <button
              type="button"
              onClick={() => setRestartNotice("")}
              style={{
                flex: "none",
                border: "1px solid #8B6B32",
                borderRadius: "4px",
                padding: "4px 8px",
                background: "transparent",
                color: "inherit",
                cursor: "pointer",
              }}
            >
              Dismiss
            </button>
          )}
        </div>
      )}

      {/* dbplat-top-bar: one style for every top control -- a status strip (chips left, tools
          right), then SCOPE tabs left and PLATFORM actions right. Same height (30 px), same type. */}
      {(() => {
        const btn = {
          height: '30px', padding: '0 12px', margin: 0, boxSizing: 'border-box',
          display: 'inline-flex', alignItems: 'center', justifyContent: 'center', whiteSpace: 'nowrap',
          fontFamily: 'var(--font-sans, system-ui, sans-serif)', fontSize: '11px', fontWeight: 500,
          letterSpacing: '0.06em', textTransform: 'uppercase', lineHeight: 1,
          background: 'var(--panel-header-bg, #34393E)', color: 'var(--color-text-primary, #E3E7EC)',
          border: '1px solid var(--border-low, #4A5058)', borderRadius: '4px', cursor: 'pointer',
        };
        const off = { opacity: 0.45, cursor: 'not-allowed' };
        // runshore-captions: WORKSPACE / SCOPE / PLATFORM -- brighter, larger, centred over their buttons.
        const cap = { fontSize: '12px', fontWeight: 500, letterSpacing: '0.02em', color: '#E3E7EC', textAlign: 'center', marginBottom: '6px' };
        // runshore-header-chips: the five status chips share the space between the title and the buttons equally.
        const chip = { ...styles.badge, height: '26px', boxSizing: 'border-box', display: 'inline-flex', alignItems: 'center', justifyContent: 'center', gap: '4px', fontSize: '11px', flex: '1 1 0', minWidth: 'max-content', whiteSpace: 'nowrap' };
        const envActions = ['deploy', ...(isCloudScope ? [] : ['verify', 'restart', 'shutdown'])];
        const envBusy = Boolean(environmentAction) || scopeSwitching;
        return (
          <>
            {/* runshore-brand-panel: RunShore on its own panel at the top of the screen */}
            <section className="runshore-brand" aria-label="RunShore" style={{ ...styles.ribbon, alignItems: 'center', gap: '12px', padding: '6px 12px', marginBottom: '8px' }}>
                <h1 title="RunShore Database Assessment Platform: Assess · Observe · Learn · Decide" style={{ display: 'flex', alignItems: 'center', gap: '8px', margin: 0, fontSize: '15px', fontWeight: 700, color: '#EBEEF1', letterSpacing: '0.01em' }}>
                  <svg width="20" height="20" viewBox="0 0 24 24" fill="none" aria-hidden="true" style={{ flex: 'none' }}>
                    <rect x="1.5" y="1.5" width="21" height="21" rx="5" fill="#1B2B3D" stroke="#4B8DCC" strokeWidth="1.5" />
                    <path d="M5 10.5c2.3-2 4.7-2 7 0s4.7 2 7 0" stroke="#4B8DCC" strokeWidth="1.8" strokeLinecap="round" />
                    <path d="M5 15.5c2.3-2 4.7-2 7 0s4.7 2 7 0" stroke="#10B981" strokeWidth="1.8" strokeLinecap="round" />
                  </svg>
                  <span>RunShore</span>
                </h1>
              <span style={{ color: '#A4AAB3', fontSize: '11px' }}>Database Assessment Platform · Assess · Observe · Learn · Decide</span>
            </section>
            <section className="runshore-top-status" style={{ ...styles.ribbon, justifyContent: 'space-between', alignItems: 'center', gap: '8px', padding: '7px 10px', marginBottom: '10px' }}>
              <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap', alignItems: 'center', flex: '1 1 auto', minWidth: 0, marginRight: '16px' }}>
                {/* runshore-brand-panel: Host is first (left); the RunShore name has its own panel above */}
                <span style={chip} title={hostInfo ? `${hostInfo.hostname} -- ${hostInfo.repo}` : 'The proxy (port 9999) is not answering'}>Host: <strong style={{color: hostInfo?.kind === 'MAC' ? '#A78BFA' : hostInfo?.kind === 'WINDOWS' ? '#22D3EE' : hostInfo?.kind === 'LINUX' ? '#F59E0B' : '#EF4444'}}>{hostInfo ? `${displayName(hostInfo.kind)}${hostInfo.detail ? ' ' + hostInfo.detail : ''}${hostInfo.branch ? ' · ' + hostInfo.branch : ''}` : '?'}</strong></span>
                <span style={chip}>Environment: <strong style={{color: '#10B981'}}>{isCloudScope ? 'Cloud' : 'Local'}</strong></span>
                <span style={chip}>Scope: <strong style={{color: '#3B82F6'}}>{displayName(domainScope || '')}</strong></span>
                <span style={chip}>Engine: <strong>{containerList.length > 0 ? 'Active' : 'None'}</strong></span>
                <span style={chip}>Telemetry: <strong>{containerList.some(c => c.name.includes('pmm')) ? 'Active' : 'None'}</strong></span>
                {/* r5 phase 13c: the meaning-search state is a status, so it lives in the status strip. Click = do the opposite. */}
                {(() => {
                  const view = teiToggleView(teiService, teiBusy);
                  return (
                    <button
                      type="button"
                      style={{ ...chip, cursor: view.disabled ? 'not-allowed' : 'pointer', opacity: view.disabled ? 0.7 : 1, font: 'inherit', fontSize: '11px', color: 'inherit' }}
                      disabled={view.disabled}
                      title={teiService === "on"
                        ? "The meaning-search service is ON (about 1 GB of memory). Click to turn it off. Ask AI keeps working with keyword search."
                        : teiService === "off"
                          ? "The meaning-search service is OFF. Click to turn it on (about 1 GB of memory). Ask AI works without it."
                          : "Checking the meaning-search service..."}
                      onClick={async () => {
                        const action = view.action;
                        if (!action) return;
                        const show = (logStream) => setActiveLogContext({
                          type: "ADMIN", name: "SYSTEM", action: "AI SEARCH", logStream,
                        });
                        setTeiBusy(action);
                        setActiveTab("ACTIVITY");
                        try {
                          await runTeiAction(action, { origin: BACKEND_ORIGIN, onUpdate: (text) => show(text) });
                        } finally {
                          setTeiBusy(null);
                          setTimeout(refreshTei, 6000); // the status is cached for a few seconds
                          refreshTei();
                        }
                      }}
                    >
                      <span aria-hidden="true" style={{ width: "8px", height: "8px", borderRadius: "50%", background: view.dot, flex: "none" }} />
                      {view.label}
                    </button>
                  );
                })()}
              </div>
              {appMode !== 'learn' && (
              <div className="runshore-btn-row" style={{ alignItems: 'center', display: 'grid', gridTemplateColumns: PLATFORM_GRID }}>
                <button type="button" style={btn} onClick={toggleConnectionInfo} title="Connection info">
                  {connectionInfoOpen ? 'Hide connect' : 'Connect'}
                </button>
                <button type="button" style={{ ...btn, gridColumn: 'span 2' }} onClick={() => setAdminCredentialsOpen(!adminCredentialsOpen)}>
                  {adminCredentialsOpen ? 'Hide administration' : 'Administration'}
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
                {/* r5 phase 10: Ask AI meaning search (TEI) on/off. Two fixed actions, no typed commands;
                    the script's own output appears in ACTIVITY. Ask AI works without it (keywords only). */}
                <button
                  type="button"
                  style={{ ...btn, color: '#F59E0B', borderColor: '#B7791F', ...(resettingStack ? off : {}) }}
                  onClick={handleResetStack}
                  disabled={resettingStack}
                >
                  {resettingStack ? 'Restarting…' : 'Restart App'}
                </button>
              </div>
              )}
            </section>

            {/* dbplat-observe-mode: one row. CUSTOMER | INHOUSE on the left; in DEMO also Scope and,
                on the right, the Platform actions. The LIVE/DEMO meaning is in each button's tooltip. */}
            <section className="runshore-top-scope-platform" style={{ display: 'flex', alignItems: 'flex-end', justifyContent: 'flex-start', gap: '24px', flexWrap: 'wrap', marginBottom: '12px', padding: '0 11px', boxSizing: 'border-box' }}>
              <div>
                <div style={cap}>Workspace</div>
                <div role="radiogroup" aria-label="Workspace" style={{ display: 'flex', gap: '6px', width: `${SIDE_WIDTH}px` }}>
                  {[{ id: 'observe', label: 'Customer', desc: "Customer-owned databases. Administration is opened when requested; database access remains read-only.", accent: '#12261E', border: '#1F5133', fg: '#56D364' },
                    { id: 'inhouse', label: 'Inhouse', desc: 'Restore a customer-supplied database dump into a RunShore database. Choose the target version; a newer target upgrades.', accent: '#1F2A3A', border: '#2E4A66', fg: '#79B8FF' },
                    { id: 'build', label: 'Demo', desc: 'Every RunShore action, as in V1, on RunShore-deployed databases: deploy, workload, failover / PITR, assess, monitor.', accent: '#2D2410', border: '#5C4813', fg: '#E3B341' }].map((m) => {
                    const on = appMode === m.id;
                    return (
                      <button key={m.id} type="button" role="radio" aria-checked={on} title={m.desc}
                        onClick={() => { if (!on) setAppMode(m.id); }}
                        style={{
                          ...btn, minWidth: '78px', flex: '1 1 auto', fontWeight: on ? 600 : 400,
                          ...(on ? { background: m.accent, borderColor: m.border, color: m.fg } : {}),
                        }}>
                        {m.label}
                      </button>
                    );
                  })}
                </div>
              </div>
            {/* runshore-platform-gate-v1: Scope and Platform in EVERY workspace (CUSTOMER, INHOUSE, DEMO). */}
            {appMode !== 'learn' && (
              <>
              {/* runshore-scope-centre: SCOPE spans the middle panel's width -- from under SCOPE to 16px before
                  the right-hand column (RIGHT_COLUMN wide, ending under Destroy) -- and centres in it. Against the
                  row's 24px gap and the PLATFORM row (PLATFORM_WIDTH), that is this negative right margin. */}
              <div style={{ flex: '1 1 auto', minWidth: 0, marginRight: `-${PLATFORM_WIDTH - RIGHT_COLUMN + 8}px` }}>
                <div style={cap}>Scope</div>
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', gap: '12px', flexWrap: 'wrap' }}>
                  <div role="radiogroup" aria-label="Scope" style={{ display: 'flex', gap: '6px' }}>
                    {scopeOptions.flatMap((group) => group.providers).map((provider) => {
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
                            ...(on ? { background: '#2E4A66', color: '#FFFFFF', fontWeight: 500 } : {}),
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
                      Please wait — switching to{' '}
                      {pendingScope ? displayName(pendingScope) : 'the new scope'}
                    </span>
                  )}
                </div>
              </div>

              <div style={{ marginLeft: 'auto' }}>
                <div style={cap}>Platform</div>
                <div className="runshore-btn-row" style={{ alignItems: 'center', display: 'grid', gridTemplateColumns: PLATFORM_GRID }}>
                  <div style={{ display: 'contents' }}>
                    {envActions.map((action) => (
                      <button
                        key={action}
                        type="button"
                        style={{ ...btn, ...(envBusy ? off : {}) }}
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
                        gridColumn: "span 3",
                        minWidth: 0,
                        width: "100%",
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
                      ...btn, gridColumn: 5, color: '#F0B1B1', borderColor: '#C66A6A',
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
                    fontSize: '11px',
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
                        fontSize: '11px',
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
              <span style={{ color: '#F9FAFB', fontSize: '11px', fontWeight: 'bold', letterSpacing: '0.06em' }}>Connection Info</span>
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
              <span style={{ color: '#F9FAFB', fontSize: '11px', fontWeight: 'bold', letterSpacing: '0.06em' }}>Admin</span>
              <button type="button" style={styles.btnRefresh} onClick={() => setAdminCredentialsOpen(false)}>✕ Close</button>
            </div>
            <div style={{ overflowY: 'auto', padding: '12px 16px' }}>
              {/* runshore-admin-credentials: Customer's Admin also holds the credentials (New Relic, Splunk ...),
                  so a key is never only reachable from the Demo workspace */}
              {appMode === 'observe' && (
                <div style={{ marginBottom: '16px' }}>
                  <CustomerDatabasesPanel styles={styles} onDemoRegistrationAction={runDemoRegistrationAction} />
                </div>
              )}
              {(
                <AdminCredentialsPanel
        styles={styles}
        adminCredentialsOpen={adminCredentialsOpen}
        domainScope={domainScope}
        selectedDB={appMode === 'observe' ? 'NONE' : selectedDB /* runshore-admin-credentials: Customer has every engine, so every credential */}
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
      ) : !platformState.ready ? (
        <PlatformGate styles={styles} scope={domainScope} platform={platformState}
          busy={Boolean(environmentAction) || scopeSwitching} onDeploy={() => handleEnvironmentAction('deploy')} />
      ) : (
      <ObserveWorkspace
        key={appMode}
        styles={styles}
        world={appMode === 'observe' ? 'live' : appMode === 'inhouse' ? 'inhouse' : 'demo'} // runshore-inhouse-ui
        view={observeView}
        onViewChange={(v) => { setActiveTab("ACTIVITY"); setObserveView(v); }} // runshore-consistent-demo-v1: each page opens on Activity
        onWorldChange={setAppMode}
        onRegistrationAction={runDemoRegistrationAction} // runshore-registration-v1
        onToolAction={runObservabilityToolAction} // runshore-tool-guard-v1
        isToolRunning={targetIsDeployed}
        liveHeaderActions={ /* runshore-customer-ops-console: CUSTOMER gets the Operations Console, as DEMO */
          <OpsActions consoleOnly domainScope={domainScope} onOpenOperationsConsole={() => setOperationsConsoleOpen(true)} height="26px" />
        }
        liveOnResult={(r) => { /* runshore-customer-feed: CUSTOMER results in the Activity feed (Copy Log), as DEMO */
          const lines = (r.lines || []).map((l) => `${l.status}  ${l.text}`);
          if (r.message) lines.push(r.message);
          setActiveLogContext({
            type: "DATABASE", name: r.title, action: "CUSTOMER",
            logStream: `${r.title}${r.running ? "\nRunning..." : ""}\n\n${lines.join("\n")}`,
            status: r.running ? "RUNNING" : r.ok ? "SUCCESS" : "ERROR",
          });
          setActiveTab("ACTIVITY");
        }}
        liveBelow={ /* runshore-customer-tabs: DEMO's tab panel with Containers and Ask AI */
          <DiscoveryPanel tabs={["ACTIVITY", "CONTAINERS", "ASK AI"]} hideActions styles={{ /* runshore-customer-feed-scroll */
              ...DEMO_PANEL_STYLES,
              centerTrack: { ...DEMO_PANEL_STYLES.centerTrack, minHeight: "320px", flex: "1 1 0" }, /* runshore-customer-scroll-all: never collapses; the column scrolls */ // runshore-customer-feed-scroll-v2
              panel: { ...DEMO_PANEL_STYLES.panel, display: "flex", flexDirection: "column" },
              panelBody: { ...(DEMO_PANEL_STYLES.panelBody || {}), flex: "1 1 0", minHeight: 0, display: "flex", flexDirection: "column" }, // runshore-customer-feed-scroll-v3
              terminalBody: { ...(DEMO_PANEL_STYLES.terminalBody || {}), flex: "1 1 0", minHeight: 0, display: "flex", flexDirection: "column" },
              terminalStream: { ...DEMO_PANEL_STYLES.terminalStream, maxHeight: "none", flex: "1 1 0", minHeight: 0, overflowY: "auto" },
            }}
            activeTab={activeTab} setActiveTab={setActiveTab} refreshTrigger={refreshTrigger}
            copyFeedback={copyFeedback} copyLogToClipboard={copyLogToClipboard}
            activeLogContext={activeLogContext} setActiveLogContext={setActiveLogContext}
            logHistory={logHistory} selectedRunKey={selectedRunKey} selectActivityRun={selectActivityRun}
            domainScope={domainScope} cloudInventoryProgress={cloudInventoryProgress} containerList={containerList}
            scoreboard={scoreboard} scoreboardScopes={scoreboardScopes} scoreboardLoading={scoreboardLoading}
            scoreboardError={scoreboardError} resetScoreboard={resetScoreboard} refreshScoreboard={refreshScoreboard}
            selectedDB={selectedDB} pipelineStatus={pipelineStatus}
            onOpenOperationsConsole={() => setOperationsConsoleOpen(true)} onRunDiagnostics={handleRunDiagnostics}
            diagnosticsRunning={diagnosticsRunning} />
        }
        demoView={(view, sharedPanel) => {
          // runshore-consistent-demo-v1: every DEMO page has the same three columns, so nothing
          // moves between pages. Left: Deployments (the database AND the observability tool,
          // always), then this page's own actions. Centre: the page, then the Activity tabs.
          // Right: Platform Status.
          const pageOps = (DEMO_OPS_GROUPS[view] || []).filter((g) => g !== 'operation');
          return {
            embedsShared: true,
            node: (
              <div className="rs-cols" style={{ display: 'grid', gridTemplateColumns: THREE_COLUMNS, gap: '16px', alignItems: 'start', minWidth: 0 }}>
                <div style={{ display: 'flex', flexDirection: 'column', gap: '16px', minWidth: 0 }}>
                  <section aria-label="Deployments" style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
                    <DatabaseOperationsPanel
                    groups={['operation']}
                    title="Choose database"
                    styles={styles}
                    selectedDB={selectedDB}
                    pipelineStatus={pipelineStatus}
                    selectedDBDeployed={selectedDBDeployed}
                    selectedDBDeployState={selectedDBDeployState}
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
                    domainScope={domainScope}
                    handleObservabilityExecution={handleObservabilityExecution}
                    />
                  </section>
                  {/* runshore-status-move: Platform status sits under Observability */}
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
                  {pageOps.length > 0 && (
                    <DatabaseOperationsPanel
                    groups={pageOps}
                    showSelect={false}
                    title={DEMO_OPS_TITLES[view]}
                    styles={styles}
                    selectedDB={selectedDB}
                    pipelineStatus={pipelineStatus}
                    selectedDBDeployed={selectedDBDeployed}
                    selectedDBDeployState={selectedDBDeployState}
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
                  {/* runshore-ops-actions: on the Databases page the RunShore databases header carries
                      Operations Console / Workloads / Run Diagnostics; the row above the tabs is then hidden. */}
                  {view === 'connect' && isValidElement(sharedPanel)
                    ? cloneElement(sharedPanel, {
                        headerActions: (
                          <OpsActions domainScope={domainScope} onOpenOperationsConsole={() => setOperationsConsoleOpen(true)}
                            onRunDiagnostics={handleRunDiagnostics} diagnosticsRunning={diagnosticsRunning}
                            selectedDB={selectedDB} pipelineStatus={pipelineStatus} height="26px" />
                        ),
                      })
                    : sharedPanel}
                  <DiscoveryPanel
                  hideActions={view === 'connect' && isValidElement(sharedPanel)}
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
                <div style={{ minWidth: 0, display: 'flex', flexDirection: 'column', gap: '16px' }}>
                  {/* runshore-apps-panel: the customer apps on DEMO's databases, above Platform status */}
                  <CollapsibleSection id="demo.apps" centerTitle style={styles.panel} aria-label="Apps">
                    <div style={styles.panelHeader}>
                      <h3 title="Client applications on DEMO's databases" style={styles.panelTitle}>Apps</h3>
                    </div>
                    <div style={{ padding: '10px 12px 12px' }}>
                      <ClientAppsTab compact containerList={containerList} domainScope={domainScope}
                        onRun={(r) => { /* runshore-apps-log-feed: app output in the Activity feed */
                          setActiveLogContext({ type: "APP", name: r.appName, action: String(r.action || "").toUpperCase(),
                            logStream: `${r.appName} -- ${r.action} -- ${r.status}\n\n${r.output || ""}`,
                            status: r.status === "running" ? "RUNNING" : r.status === "success" ? "SUCCESS" : "ERROR" });
                          if (r.status === "running" && !r.output) setActiveTab("ACTIVITY");
                        }} />
                    </div>
                  </CollapsibleSection>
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
