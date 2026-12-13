// dbplat-observe-api: client for the OBSERVE (customer database) API.
// Every call goes to /api/v1/observe/... so the backend can enforce the
// BUILD / OBSERVE boundary at one prefix. Passwords are sent once, when a
// database is added, and are never returned by the API.
import { BACKEND_ORIGIN, onRunShoreHost } from "../../services/hosts";
import { dbContext } from "./dbContext";
import { isLive, readAppMode } from "./observeMode";

const BASE = `${BACKEND_ORIGIN}/api/v1/observe/customer-databases`;
// runshore-workspace-scope: every call names the workspace the screen belongs to (backend guardrail G2).
let WORKSPACE = "";
export const setObserveWorkspace = (ws) => { WORKSPACE = ws || ""; };
const scoped = (path) => (WORKSPACE ? `${path}${path.includes("?") ? "&" : "?"}workspace=${encodeURIComponent(WORKSPACE)}` : path);

export class ObserveNotAvailable extends Error {
  constructor() {
    super("This RunShore version cannot manage customer databases yet.");
    this.name = "ObserveNotAvailable";
  }
}

async function call(path, options = {}) {
  return callUrl(`${BASE}${scoped(path)}`, options);
}

async function callUrl(url, options = {}) {
  let response;
  try {
    response = await fetch(url, {
      headers: { "Content-Type": "application/json" },
      ...options,
    });
  } catch (error) {
    throw new Error(`The RunShore backend is not answering (${error instanceof Error ? error.message : String(error)}).`, { cause: error });
  }
  let data;
  try {
    data = await response.json();
  } catch {
    data = {};
  }
  // A 404 without a RunShore error message means the API itself is missing (older
  // RunShore). A 404 with one is a normal answer, such as "No reading yet".
  if (response.status === 404 && !data.error) {
    throw new ObserveNotAvailable();
  }
  if (!response.ok) {
    const failure = new Error(data.error || `Request failed (HTTP ${response.status}).`);
    failure.status = response.status;
    failure.checks = Array.isArray(data.checks) ? data.checks : [];
    failure.monitor = data.monitor || null;
    failure.collectors = Array.isArray(data.collectors) ? data.collectors : [];
    throw failure;
  }
  return data;
}

// Read the registration state for one database/tool pair. This is deliberately
// status-only; mutations continue through the shared RunShore execution pipeline.
export async function getRegistrationStatus(database, tool, scope = "kubernetes") {
  const db = String(database || "").trim().toLowerCase();
  const collector = String(tool || "").trim().toLowerCase();
  const requestedScope = String(scope || "kubernetes").trim().toLowerCase();
  const activeScope = ["docker", "kubernetes", "aws", "azure", "gcp"].includes(requestedScope)
    ? requestedScope
    : "kubernetes";
  if (!db || !collector) throw new Error("A database engine and observability tool are required.");

  let response;
  try {
    response = await fetch(
      `${BACKEND_ORIGIN}/api/v1/registration/status/${encodeURIComponent(db)}/${encodeURIComponent(collector)}?scope=${encodeURIComponent(activeScope)}`,
    );
  } catch (error) {
    throw new Error(`The registration status API is not answering (${error instanceof Error ? error.message : String(error)}).`, { cause: error });
  }
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(data.error || `Registration status request failed (HTTP ${response.status}).`);
  return data;
}

// listCustomerDatabases returns the databases of the world on screen: LIVE shows the
// customer's, INHOUSE RunShore's copies, DEMO RunShore's demo databases. The backend still enforces what each may do.
// runshore-inhouse-list-filter: INHOUSE keeps its own rows (they used to fall through to DEMO and were all hidden).
export const listCustomerDatabases = async () => {
  const data = await call("");
  const mode = readAppMode();
  const want = mode === "inhouse" ? "INHOUSE" : isLive(mode) ? "LIVE" : "DEMO";
  return { ...data, databases: (Array.isArray(data.databases) ? data.databases : []).filter((db) => dbContext(db) === want) };
};
export const addCustomerDatabase = (record) => call("", { method: "POST", body: JSON.stringify(record) });
export const editCustomerDatabase = (name, changes) => call(`/${encodeURIComponent(name)}`, { method: "PUT", body: JSON.stringify(changes) });
// runshore-cdb-password-v1: store a new monitoring password in RunShore (the customer's account is the source of truth)
export const changeCustomerDatabasePassword = (name, password) => call(`/${encodeURIComponent(name)}/password`, { method: "PUT", body: JSON.stringify({ password }) });
export const removeCustomerDatabase = (name) => call(`/${encodeURIComponent(name)}`, { method: "DELETE" });
export const createCustomerDatabaseBackup = (name, user, password, database = "") =>
  call(`/${encodeURIComponent(name)}/backup`, {
    method: "POST",
    body: JSON.stringify({ user, password, database }),
  });
export const getCustomerDatabaseBackups = (name) =>
  call(`/${encodeURIComponent(name)}/backups`);
export const customerDatabaseBackupDownloadUrl = (name, id) =>
  `${BASE}/${encodeURIComponent(name)}/backups/${encodeURIComponent(id)}${WORKSPACE ? `?workspace=${encodeURIComponent(WORKSPACE)}` : ""}`;

// runshore-cdb-tools: tool = "pmm" (default, no parameter) | "newrelic" ... -- the backend runs that tool's adapter.
const toolQuery = (tool) => (tool && tool !== "pmm" ? `?tool=${encodeURIComponent(tool)}` : "");
// runshore-inhouse-import-v2: an Inhouse copy's own actions (they belong to the Inhouse workspace).
const INHOUSE = `${BACKEND_ORIGIN}/api/v1/inhouse`;
export const stopInhouseCopy = (importId) => callUrl(`${INHOUSE}/imports/${encodeURIComponent(importId)}/stop?workspace=inhouse`, { method: "POST" });
export const startInhouseCopy = (importId) => callUrl(`${INHOUSE}/imports/${encodeURIComponent(importId)}/start?workspace=inhouse`, { method: "POST" });
export const dropInhouseImport = (importId) => callUrl(`${INHOUSE}/imports/${encodeURIComponent(importId)}?workspace=inhouse`, { method: "DELETE" });
export const dropInhouseOrphan = (name) => callUrl(`${INHOUSE}/orphans/${encodeURIComponent(name)}?workspace=inhouse`, { method: "DELETE" });
export const testCustomerDatabase = (name, tool) => call(`/${encodeURIComponent(name)}/test${toolQuery(tool)}`, { method: "POST" });
export const registerCustomerDatabase = (name, tool) => call(`/${encodeURIComponent(name)}/register${toolQuery(tool)}`, { method: "POST" });
export const unregisterCustomerDatabase = (name, tool) => call(`/${encodeURIComponent(name)}/unregister${toolQuery(tool)}`, { method: "POST" });
export const discoverCustomerDatabase = (name) => call(`/${encodeURIComponent(name)}/discover`, { method: "POST" });
export const getCustomerDatabaseDiscovery = (name) => call(`/${encodeURIComponent(name)}/discover`);
export const readCustomerDatabaseActivity = (name) => call(`/${encodeURIComponent(name)}/activity`, { method: "POST" });
export const getCustomerDatabaseActivity = (name) => call(`/${encodeURIComponent(name)}/activity`);
export const runCustomerDatabaseAssessment = (name) => call(`/${encodeURIComponent(name)}/assess`, { method: "POST" });
export const getCustomerDatabaseAssessment = (name) => call(`/${encodeURIComponent(name)}/assess`);
export const checkCustomerDatabaseMonitoring = (name) => call(`/${encodeURIComponent(name)}/monitor`, { method: "POST" });

// runshore-web-open-v1 (12 Dec 2026): make sure RunShore's port forward is up, then open the page.
// When the backend could not start the forward, the tab closes and its error is shown (it used to
// open anyway and show "refused to connect"). runshore-web-host-v1: the link uses RunShore's host.
async function openTunnelled(tool, endpoint, pageUrl) {
  const tab = window.open("about:blank", "_blank");
  try {
    const response = await fetch(`${BACKEND_ORIGIN}${endpoint}`, { method: "POST" });
    const data = await response.json().catch(() => ({}));
    if (!response.ok || !data.ok) throw new Error(data.error || `HTTP ${response.status}`);
    const url = onRunShoreHost(pageUrl(data));
    if (tab) {
      tab.opener = null;
      tab.location.href = url;
    } else {
      window.open(url, "_blank", "noopener,noreferrer");
    }
    return data;
  } catch (error) {
    if (tab) tab.close();
    throw new Error(`${tool} could not be opened (${error instanceof Error ? error.message : String(error)}).`, { cause: error });
  }
}

// openPMM opens a PMM page (path like "/graph/d/...") in a new tab.
export const openPMM = (path) => openTunnelled("PMM", "/api/v1/pmm/web-access",
  (data) => `${String(data.url || "https://127.0.0.1:18443/graph/login").replace(/\/graph\/login$/, "")}${path}`);
// openSplunkPage opens a full Splunk Web address in a new tab.
export const openSplunkPage = (url) => openTunnelled("Splunk", "/api/v1/splunk/web-access", () => url);
