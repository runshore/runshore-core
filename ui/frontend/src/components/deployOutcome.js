// runshore-deploy-state-v1
//
// The Database panel's header shows one of: Deploying… / Deployed / Failed / Not deployed.
//   Deployed     only when every database pod is ready (not just present).
//   Deploying…   database pods exist but are not all ready yet.
//   Failed       a database pod has failed (crash loop, image pull, OOM ...), or the last DEPLOY
//                started from this browser tab ended in an error. That stays until the next
//                DEPLOY or DESTROY of the same database starts.
// While a job started from the panel runs, the panel still shows the job's own label
// (operationProgress.js). Same rules for every database engine and every scope.
//
// The "last DEPLOY failed" mark is kept in sessionStorage (this tab only; it survives a reload)
// and read through useSyncExternalStore, so every panel showing the database agrees.
import { useSyncExternalStore } from "react";

const EVENT = "runshore-deploy-outcome";
const key = (db) => `runshore.deployFailed.${String(db || "").toUpperCase()}`;

function readFailed(db) {
  try {
    return window.sessionStorage.getItem(key(db)) === "1";
  } catch {
    return false;
  }
}

export function markDeployOutcome(db, failed) {
  try {
    if (failed) window.sessionStorage.setItem(key(db), "1");
    else window.sessionStorage.removeItem(key(db));
  } catch {
    // storage unavailable: the pod state alone decides the label
  }
  try {
    window.dispatchEvent(new Event(EVENT));
  } catch {
    // no window (tests)
  }
}

function subscribe(callback) {
  window.addEventListener(EVENT, callback);
  return () => window.removeEventListener(EVENT, callback);
}

export function useDeployFailed(db) {
  return useSyncExternalStore(subscribe, () => readFailed(db), () => false);
}

// podState: "NONE" | "STARTING" | "READY" | "ERROR" from useContainerInventory, or null when unknown.
export function deployStateText({ deployed, podState, deployFailed }) {
  if (deployFailed || podState === "ERROR") return "FAILED";
  if (podState === "STARTING") return "DEPLOYING…";
  if (podState === "READY" || (podState == null && deployed)) return "DEPLOYED";
  return "NOT DEPLOYED";
}
