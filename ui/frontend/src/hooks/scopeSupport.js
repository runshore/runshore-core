/*
 * Which database runs on which scope (dbplat-scope-support).
 * One rule used by the DATABASE panel, the action guards and the scoreboard.
 * Every database RunShore ships runs on every scope, so the local-only list is empty;
 * the rule stays so a database that cannot run on a cloud can be listed here again.
 */
export const CLOUD_SCOPES = ["aws", "azure", "gcp"];
export const LOCAL_ONLY_DATABASES = [];
export const LOCAL_ONLY_NOTE =
  "This database is available on request on AWS, Azure and GCP. Included now: local Kubernetes.";
export const ON_REQUEST_LABEL = "ON REQUEST";

export function databaseRunsOn(database, scope) {
  const db = String(database || "").toUpperCase();
  const sc = String(scope || "").toLowerCase();
  return !(LOCAL_ONLY_DATABASES.includes(db) && CLOUD_SCOPES.includes(sc));
}
