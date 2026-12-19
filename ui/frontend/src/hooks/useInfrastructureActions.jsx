/*
 * AI-generated refactor.
 * Extracted from App.jsx.
 * Owns Kubernetes and infrastructure pipeline actions.
 */
export default function useInfrastructureActions({
  setClusterInfraPanelOpen,
  interceptPipeline,
  pipelineStatus,
}) {
  // Confirmed real gap: handleDatabaseExecution (usePipeline.js) checks
  // pipelineStatus === 'RUNNING' before calling interceptPipeline, but
  // these three handlers called interceptPipeline directly, with no
  // equivalent guard at all. A double-click (or any rapid re-click)
  // on Destroy Infrastructure while a previous destroy was still
  // running could fire a second concurrent terraform destroy against
  // the same state -- exactly what produces "Error acquiring the
  // state lock" from a second, redundant process rather than a
  // genuine external conflict.
  const blockedIfRunning = () => {
    if (pipelineStatus === 'RUNNING') {
      alert(
        '[BLOCKED] Another platform activity is already running. ' +
        'Wait for the current operation to finish.'
      );
      return true;
    }
    return false;
  };

  const handleDeployKubernetes = () => {
    if (blockedIfRunning()) return;
    setClusterInfraPanelOpen(false);
    interceptPipeline("DATABASE", "KUBERNETES", "DEPLOY");
  };

  const handleDestroyKubernetesCluster = () => {
    if (blockedIfRunning()) return;
    setClusterInfraPanelOpen(false);
    interceptPipeline("DATABASE", "KUBERNETES", "DESTROY");
  };

  const handleDestroyInfrastructure = () => {
    if (blockedIfRunning()) return;
    setClusterInfraPanelOpen(false);
    interceptPipeline("DATABASE", "INFRASTRUCTURE", "DESTROY");
  };

  return {
    handleDeployKubernetes,
    handleDestroyKubernetesCluster,
    handleDestroyInfrastructure,
  };
}
