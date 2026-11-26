// dbplat-observe-api: client for the OBSERVE (customer database) API.
// Every call goes to /api/v1/observe/... so the backend can enforce the
// BUILD / OBSERVE boundary at one prefix. Passwords are sent once, when a
// database is added, and are never returned by the API.
import { BACKEND_ORIGIN } from "../../services/hosts";
import { dbContext } from "./dbContext";
import { isLive, readAppMode } from "./observeMode";

const BASE = `${BACKEND_ORIGIN}/api/v1/observe/customer-databases`;

export class ObserveNotAvailable extends Error {
  constructor() {
    super("This RunShore version cannot manage customer databases yet.");
    this.name = "ObserveNotAvailable";
  }
}

async function call(path, options = {}) {
  let response;
  try {
    response = await fetch(`${BASE}${path}`, {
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

// listCustomerDatabases returns the databases of the world on screen: LIVE shows the
// customer's, DEMO shows RunShore's. The backend still enforces what each may do.
export const listCustomerDatabases = async () => {
  const data = await call("");
  const want = isLive(readAppMode()) ? "LIVE" : "DEMO";
  return { ...data, databases: (Array.isArray(data.databases) ? data.databases : []).filter((db) => dbContext(db) === want) };
};
export const addCustomerDatabase = (record) => call("", { method: "POST", body: JSON.stringify(record) });
export const editCustomerDatabase = (name, changes) => call(`/${encodeURIComponent(name)}`, { method: "PUT", body: JSON.stringify(changes) });
export const removeCustomerDatabase = (name) => call(`/${encodeURIComponent(name)}`, { method: "DELETE" });
export const testCustomerDatabase = (name) => call(`/${encodeURIComponent(name)}/test`, { method: "POST" });
export const registerCustomerDatabase = (name) => call(`/${encodeURIComponent(name)}/register`, { method: "POST" });
export const unregisterCustomerDatabase = (name) => call(`/${encodeURIComponent(name)}/unregister`, { method: "POST" });
export const discoverCustomerDatabase = (name) => call(`/${encodeURIComponent(name)}/discover`, { method: "POST" });
export const getCustomerDatabaseDiscovery = (name) => call(`/${encodeURIComponent(name)}/discover`);
export const readCustomerDatabaseActivity = (name) => call(`/${encodeURIComponent(name)}/activity`, { method: "POST" });
export const getCustomerDatabaseActivity = (name) => call(`/${encodeURIComponent(name)}/activity`);
export const runCustomerDatabaseAssessment = (name) => call(`/${encodeURIComponent(name)}/assess`, { method: "POST" });
export const getCustomerDatabaseAssessment = (name) => call(`/${encodeURIComponent(name)}/assess`);
export const checkCustomerDatabaseMonitoring = (name) => call(`/${encodeURIComponent(name)}/monitor`, { method: "POST" });

// openPMM makes sure RunShore's PMM port forward is up, then opens a PMM page
// (path like "/graph/d/...") in a new tab.
export async function openPMM(path) {
  const tab = window.open("about:blank", "_blank");
  try {
    const response = await fetch(`${BACKEND_ORIGIN}/api/v1/pmm/web-access`, { method: "POST" });
    const data = await response.json().catch(() => ({}));
    const base = String(data.url || "https://127.0.0.1:18443/graph/login").replace(/\/graph\/login$/, "");
    if (tab) tab.location.href = `${base}${path}`;
    return data;
  } catch (error) {
    if (tab) tab.close();
    throw new Error(`PMM could not be opened (${error instanceof Error ? error.message : String(error)}).`, { cause: error });
  }
}
