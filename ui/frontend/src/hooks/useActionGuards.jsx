import { databaseRunsOn } from "./scopeSupport"; // dbplat-sybase-local-only

export default function useActionGuards({
  pipelineStatus,
  workloadStatus,
  domainScope,
  selectedDB,
  selectedTool,
  selectedDBDeployed,
  selectedToolDeployed,
  dbAction,
  obsAction,
}) {
  const pipelineRunning = pipelineStatus === "RUNNING";
  const workloadRunning = workloadStatus === "RUNNING";

  const databaseSelected =
    selectedDB && selectedDB !== "NONE";

  const observabilitySelected =
    selectedTool && selectedTool !== "NONE";

  const isDatabaseActionBlocked = (requestedAction) =>
    !databaseSelected ||
    !databaseRunsOn(selectedDB, domainScope) ||
    pipelineRunning ||
    (
      // Nothing to act on: only DEPLOY (create) and DESTROY (idempotent
      // cleanup of partial deployments) are meaningful when the selected
      // database is not deployed in the current scope.
      !selectedDBDeployed &&
      requestedAction !== "DEPLOY" &&
      requestedAction !== "DESTROY" &&
      // Always allow stopping an orphaned workload (still gated below on
      // the workload actually running).
      requestedAction !== "STOP WORKLOAD" &&
      requestedAction !== "INSIGHTS" && // dbplat-insights
      requestedAction !== "RECOVER"
    ) ||
    (
      (requestedAction === "DEPLOY REPLICA" ||
        requestedAction === "DESTROY REPLICA") &&
      (
        !["MYSQL", "POSTGRESQL", "MONGODB"].includes(selectedDB) ||
        !["kubernetes", "aws", "azure", "gcp"].includes(domainScope)
      )
    ) ||
    (
      domainScope === "docker" &&
      selectedDBDeployed &&
      requestedAction === "DEPLOY"
    ) ||
    (
      workloadRunning &&
      requestedAction !== "STOP WORKLOAD" &&
      requestedAction !== "VALIDATE" &&
      requestedAction !== "ASSESSMENT" &&
      requestedAction !== "INSIGHTS" && // dbplat-insights
      requestedAction !== "FAILOVER" && // dbplat-tests-under-load
      requestedAction !== "DEPLOY REPLICA" // dbplat-tests-under-load
    ) ||
    (
      requestedAction === "FAILOVER" &&
      (
        !["MYSQL", "POSTGRESQL", "MONGODB"].includes(selectedDB) ||
        !["kubernetes", "aws", "azure", "gcp"].includes(domainScope)
      )
    ) ||
    (
      requestedAction === "RECOVER" &&
      (
        !["MYSQL", "POSTGRESQL", "MONGODB", "SYBASE"].includes(selectedDB) ||
        !["kubernetes", "aws", "azure", "gcp"].includes(domainScope)
      )
    ) ||
    (
      !workloadRunning &&
      requestedAction === "STOP WORKLOAD"
    );

  const dbActionBlocked = isDatabaseActionBlocked(dbAction);

  const isObservabilityActionBlocked = (requestedAction) =>
    !observabilitySelected ||
    pipelineRunning ||
    (
      domainScope === "docker" &&
      selectedToolDeployed &&
      requestedAction === "DEPLOY"
    );

  const obsActionBlocked =
    isObservabilityActionBlocked(obsAction);

  return {
    dbActionBlocked,
    isDatabaseActionBlocked,
    obsActionBlocked,
    isObservabilityActionBlocked,
  };
}
