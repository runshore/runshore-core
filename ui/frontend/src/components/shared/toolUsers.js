// runshore-shared-tools (guardrail G6): observability tools belong to the platform. A tool may not be
// stopped or destroyed while any workspace still has a database registered with it.
import { listCustomerDatabases } from "../observe/observeApi";

const TOOL_IDS = { PMM: "pmm", NEWRELIC: "newrelic", "NEW RELIC": "newrelic", SPLUNK: "splunk" };

export const toolId = (name) => TOOL_IDS[String(name || "").trim().toUpperCase()] || String(name || "").trim().toLowerCase();

// toolUsers returns the names of the Customer (and later Inhouse) databases registered with the tool.
// The list cannot be read -> null (unknown): callers refuse rather than guess.
export async function toolUsers(name) {
  const id = toolId(name);
  try {
    const data = await listCustomerDatabases();
    const rows = Array.isArray(data?.databases) ? data.databases : [];
    return rows
      .filter((db) => !db.deployed)
      .filter((db) => (id === "pmm" ? Boolean(db.registered) : Boolean(db.tools?.[id])))
      .map((db) => db.name);
  } catch {
    return null;
  }
}

export const toolInUseMessage = (label, users) => users === null
  ? `Could not check which databases use ${label}, so it was not stopped. Try again.`
  : `${label} still collects from ${users.join(", ")}. Unregister them first (Databases, then Registration), then stop ${label}.`;
