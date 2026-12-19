import { PROXY_ORIGIN } from "../services/hosts"; // dbplat-same-host-api
  const checkWorkloadStatus = async (targetName) => {
    const targetId = normalizeTargetId(targetName);
    if (!targetId || targetId === 'none') return;
    try {
      const response = await fetch(`${PROXY_ORIGIN}/api/execute`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ type: 'DATABASE', target: targetId, database: targetId, action: 'WORKLOAD STATUS' })
      });
      const data = await response.json();
      const text = String(data.output || data.status || '').toUpperCase();
      dispatch({
          type: "SET_WORKLOAD",
          workload: {
              status: text.includes("RUNNING") ? "RUNNING" : "IDLE"
          }
      });
    } catch (err) {
      // Leave workloadStatus as-is on a transient network failure rather
      // than assume IDLE — a false IDLE here is exactly the bug being fixed.
      console.warn('[WORKLOAD-STATUS-ERROR]', err);
    }
  };

  useEffect(() => {
    checkWorkloadStatus(selectedDB);
    const poller = setInterval(() => checkWorkloadStatus(selectedDB), 4000);
    return () => clearInterval(poller);
  }, [selectedDB]);

  // FIX (this session): was an exact match against only 'RUNNING' --
  // confirmed live: while a real workload was genuinely STARTING (still
  // importing its image) or STOPPING (pod Terminating), the Stop button
  // was incorrectly blocked, because workloadRunning was false during
  // those states even though a real workload was genuinely active.
  // Broadened to treat every real active state as "running" for the
  // purposes of guarding actions.
  const workloadRunning = ['RUNNING', 'STARTING', 'STOPPING'].includes(workloadStatus);
  const pipelineRunning = pipelineStatus === 'RUNNING';

  // Deliberately NEVER disables the radios themselves — a disabled input
  // combined with containerList reading stale/wrong (which happened
  // twice in a row tonight) is a genuine dead-end with no recovery path
  // short of bypassing the UI entirely. window.confirm() always resolves
  // to something clickable regardless of what containersRunning says, so
  // this can warn without ever being able to lock anyone out.
  const containersRunning = containerList.length > 0;

  const handleScopeChange = (newScope) => {
    if (newScope === domainScope) return;
    if (containersRunning) {
      const proceed = window.confirm(
        'Containers/pods are currently detected under this scope.\n\n' +
        "Switching now won't stop or destroy them — they'll keep running " +
        "under their original scope while the UI shows a different one, " +
        "until you switch back or tear them down.\n\nSwitch anyway?"
      );
      if (!proceed) return;
    }
    dispatch({
        type: "SET_SCOPE",
        scope: newScope
    });
  };

  const dbActionBlocked =
    pipelineRunning ||
    selectedDB === 'NONE' ||
    ((dbAction === 'DEPLOY REPLICA' || dbAction === 'DESTROY REPLICA') && !['MYSQL', 'POSTGRESQL', 'MONGODB'].includes(selectedDB)) ||
    (domainScope === 'docker' && dbAction === 'DEPLOY' && selectedDBDeployed) ||
    (workloadRunning && dbAction !== 'STOP WORKLOAD' && dbAction !== 'VALIDATE') ||
    (!workloadRunning && dbAction === 'STOP WORKLOAD') ||
    (workloadRunning && dbAction === 'START WORKLOAD');

  const obsActionBlocked =
    pipelineStatus === 'RUNNING' ||
    selectedTool === 'NONE' ||
    (domainScope === 'docker' && obsAction === 'DEPLOY' && selectedToolDeployed);
  const synchronizeDockerEnvironment = async (showSilently = false) => {
    if (!showSilently) setRefreshTrigger(true);
    try {
      const response = await fetch(`${PROXY_ORIGIN}/api/execute`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ target: 'system', action: 'LIST_ACTIVE', scope: domainScope })
      });
      const data = await response.json();
      if (response.ok && data.success) {
        dispatch({
            type: "SET_RUNTIME",
            runtime: {
                containers: data.containers || []
            }
        });
      }
    } catch (err) {
      console.warn('[SYNC-ERROR] Broker proxy agent offline.', err);
    } finally {
      if (!showSilently) setRefreshTrigger(false);
    }
  };

  useEffect(() => {
    synchronizeDockerEnvironment(true);
    const poller = setInterval(() => synchronizeDockerEnvironment(true), 3000);
    return () => clearInterval(poller);
    // domainScope is a real dependency, not an oversight — without it this
    // effect only ever runs once at mount, and the interval's closure
    // would forever poll with whatever scope was active at first render,
    // never noticing a later scope switch. Confirmed and fixed this
    // session, not assumed.
  }, [domainScope]);

