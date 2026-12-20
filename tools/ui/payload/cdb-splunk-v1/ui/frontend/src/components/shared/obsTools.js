// runshore-registration-v1: observability tools and where each can be registered.
// Shared by the Registration panel and every database table.

// Which engines each tool supports, and whether RunShore can register it against a
// customer database yet (PMM and New Relic have remote adapters; Splunk not yet).
export const OBS_TOOLS = [
  { id: "pmm", label: "PMM", engines: ["mysql", "postgresql", "mongodb"], customer: ["mysql", "postgresql", "mongodb"] },
  { id: "newrelic", label: "New Relic", engines: ["mysql", "postgresql", "mongodb", "sybase"], customer: ["mysql", "postgresql", "mongodb", "sybase"] }, // runshore-cdb-tools
  { id: "splunk", label: "Splunk", engines: ["mysql", "postgresql", "mongodb", "sybase"], customer: ["mysql", "postgresql", "mongodb", "sybase"] }, // runshore-cdb-splunk
];

// toolAvailability says whether a tool can be used for this database, and why not.
const ENGINE_NAMES = { mysql: "MySQL", postgresql: "PostgreSQL", mongodb: "MongoDB", sybase: "Sybase ASE" };

export function toolAvailability(tool, db, isCustomer) {
  const engine = String(db?.engine || "").toLowerCase();
  // Registration follows what is actually running: a local database must be running,
  // a remote (customer) database must have passed its connection test.
  // runshore-obs-messages: the most basic reason first -- what the tool cannot do at all, then what is
  // not built yet, then the state of this database.
  const name = ENGINE_NAMES[engine] || engine || "this engine";
  if (!tool.engines.includes(engine)) return { ok: false, reason: `${tool.label} does not support ${name}.` };
  if (isCustomer && !tool.customer.includes(engine)) {
    return { ok: false, reason: tool.customer.length
      ? `${tool.label} registration for customer ${name} databases is not built yet.`
      : `${tool.label} registration for customer databases is not built yet.` };
  }
  if (db?.deployed && String(db?.status || "").toLowerCase() !== "running") return { ok: false, reason: "The database is not running. Start it first." };
  if (isCustomer && db?.lastResult && db.lastResult !== "OK") return { ok: false, reason: "The last connection test failed. Run Test connection first." };
  return { ok: true, reason: "" };
}
