// runshore-registration-v1: observability tools and where each can be registered.
// Shared by the Registration panel and every database table.

// Which engines each tool supports, and whether RunShore can register it against a
// customer database yet (customer registration is PMM only until the remote scripts exist).
export const OBS_TOOLS = [
  { id: "pmm", label: "PMM", engines: ["mysql", "postgresql", "mongodb"], customer: ["mysql", "postgresql"] },
  { id: "newrelic", label: "New Relic", engines: ["mysql", "postgresql", "mongodb", "sybase"], customer: [] },
  { id: "splunk", label: "Splunk", engines: ["mysql", "postgresql", "mongodb", "sybase"], customer: [] },
];

// toolAvailability says whether a tool can be used for this database, and why not.
export function toolAvailability(tool, db, isCustomer) {
  const engine = String(db?.engine || "").toLowerCase();
  // Registration follows what is actually running: a local database must be running,
  // a remote (customer) database must have passed its connection test.
  if (db?.deployed && String(db?.status || "").toLowerCase() !== "running") return { ok: false, reason: "The database is not running. Start it first." };
  if (isCustomer && db?.lastResult && db.lastResult !== "OK") return { ok: false, reason: "The last connection test failed. Run Test connection first." };
  if (!tool.engines.includes(engine)) return { ok: false, reason: `${tool.label} does not support ${engine || "this engine"}.` };
  if (isCustomer && !tool.customer.includes(engine)) return { ok: false, reason: `${tool.label} registration for customer ${engine} databases is not available yet.` };
  return { ok: true, reason: "" };
}
