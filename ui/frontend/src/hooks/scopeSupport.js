/*
 * Which database runs on which scope (dbplat-sybase-local-only).
 * One rule used by the DATABASE panel, the action guards and the scoreboard.
 * Sybase's image is built from the user's own SAP installer and is never
 * published, so on the clouds it is available on request.
 */
export const CLOUD_SCOPES = ["aws", "azure", "gcp"];
export const LOCAL_ONLY_DATABASES = ["SYBASE"];
export const LOCAL_ONLY_NOTE =
  "Sybase on AWS, Azure and GCP is available on request (it needs your licensed SAP image in a private registry on that cloud). Included now: local Kubernetes.";
export const ON_REQUEST_LABEL = "ON REQUEST";

export function databaseRunsOn(database, scope) {
  const db = String(database || "").toUpperCase();
  const sc = String(scope || "").toLowerCase();
  return !(LOCAL_ONLY_DATABASES.includes(db) && CLOUD_SCOPES.includes(sc));
}
