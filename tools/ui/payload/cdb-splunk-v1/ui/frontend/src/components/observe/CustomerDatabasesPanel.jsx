import React from "react";
// dbplat-observe-connect: OBSERVE > Connect, and OBSERVE ADMIN.
// runshore-registration-v1: observability registration is the common Registration panel
// (../shared/ObsRegistration.jsx): one database, many tools, chosen by the user.
// Lists customer databases and adds new ones. Registration always starts here,
// in both directions:
//   pull -- RunShore connects out to the customer database (host, port, account).
//   push -- the customer's host sends to RunShore (an agent pack is generated).
// The monitoring account must not be able to change data; the backend refuses
// accounts with data-changing or admin rights at Test connection.
import { useCallback, useEffect, useRef, useState } from "react";
import {
  ObserveNotAvailable,
  addCustomerDatabase,
  editCustomerDatabase,
  listCustomerDatabases,
  registerCustomerDatabase,
  removeCustomerDatabase,
  testCustomerDatabase,
  unregisterCustomerDatabase,
  getRegistrationStatus,
} from "./observeApi";
import { isLive, readAppMode } from "./observeMode";
import ContextBadge from "./ContextBadge";
import { RegistrationCell, RegistrationDrawer } from "../shared/ObsRegistration";
import { CollapseButton, headerToggle } from "../shared/CollapsibleSection"; // runshore-collapse-end
import { OBS_TOOLS } from "../shared/obsTools";
import useCollapsed from "../shared/useCollapsed";
import CollapsibleSection from "../shared/CollapsibleSection";
import { TWO_COLUMNS } from "../shared/layout";

const ENGINES = [
  { id: "mysql", label: "MySQL", port: 3306, short: "mysql" },
  { id: "postgresql", label: "PostgreSQL", port: 5432, short: "pg" },
  { id: "mongodb", label: "MongoDB", port: 27017, short: "mongo" },
  { id: "sybase", label: "Sybase ASE", port: 5000, short: "ase" },
];

// Use the existing registration matrix: PMM supports MySQL, PostgreSQL and
// MongoDB; New Relic and Splunk also support SAP ASE.
const DEMO_COLLECTORS = OBS_TOOLS; // one list for every workspace (runshore-registration-v1)
const isDemoRow = (db) => Boolean(db?.deployed)
  || String(db?.context || "").toUpperCase() === "DEMO"
  || (String(db?.owner || "").toLowerCase() === "runshore" && /^demo-(mysql|postgresql|mongodb|sybase)$/.test(String(db?.name || "")));

// Saved RunShore DEMO MySQL/PostgreSQL records use the existing OBSERVE
// customer_db.sh registration path (the proven MySQL template). Synthetic
// deployed rows and other engines/tools use the shared REGISTRATION pipeline.
const usesSavedObservePMM = (db) => {
  const engine = String(db?.engine || "").toLowerCase();
  return !db?.deployed
    && String(db?.context || "").toUpperCase() === "DEMO"
    && String(db?.owner || "").toLowerCase() === "runshore"
    && ["mysql", "postgresql"].includes(engine)
    && String(db?.name || "").toLowerCase() === `demo-${engine}`;
};

const demoScope = (db) => {
  const value = String(db?.where || "kubernetes").trim().toLowerCase();
  return ["docker", "kubernetes", "aws", "azure", "gcp"].includes(value) ? value : "kubernetes";
};

// slug turns "Acme WordPress" into "acme-wordpress" (the name rule).
const slug = (text) => text.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+/, "").slice(0, 41);
const suggestName = (customer, engine) => {
  const base = slug(customer).replace(/-+$/, "");
  const short = (ENGINES.find((e) => e.id === engine) || {}).short || engine;
  return base ? `${base}-${short}` : "";
};

const EMPTY_FORM = {
  customer: "",
  name: "",
  engine: "mysql",
  direction: "pull",
  location: "another",
  host: "",
  port: "3306",
  database: "",
  user: "runshore_monitor",
  password: "",
};

const NAME_PATTERN = /^[a-z0-9][a-z0-9-]{1,40}$/;

const btn = {
  height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A",
  background: "#272C36", color: "#E3E7EC", fontSize: "11px", fontWeight: 500, cursor: "pointer",
  fontFamily: "var(--font-sans)",
};
const btnMain = { ...btn, background: "#246B52", borderColor: "#347D63", color: "#FFFFFF" };
const btnStop = { ...btn, background: "#383C40", borderColor: "#C66A6A", color: "#F0B1B1" }; // runshore-consistent-demo-v1: stop-type
// While an action runs, only the pressed button pulses and names the action ("Registering...").
// The Status column stays as it is until the action has finished (then the list is reloaded).
const WORKING = { Test: "Testing...", Register: "Registering...", Unregister: "Unregistering...", Remove: "Removing...", Save: "Saving..." };
const PULSE_CSS = "@keyframes rsObservePulse{0%,100%{opacity:1}50%{opacity:.4}}";
const pulse = { animation: "rsObservePulse 1.2s ease-in-out infinite" };
const btnWorking = { ...btn, background: "#1F2A3A", borderColor: "#2E4A66", color: "#79B8FF", cursor: "wait", opacity: 1, ...pulse };
const label = { display: "flex", flexDirection: "column", gap: "5px", fontSize: "11px", color: "#A4AAB3" };
const pill = (tone) => {
  const tones = {
    ok: { background: "#12261E", color: "#56D364", border: "#1F5133" },
    warn: { background: "#2D2410", color: "#E3B341", border: "#5C4813" },
    bad: { background: "#2D1517", color: "#F28B82", border: "#6B2C2F" },
    info: { background: "#1F2A3A", color: "#79B8FF", border: "#2E4A66" },
  };
  const t = tones[tone] || tones.info;
  return { display: "inline-block", padding: "2px 8px", borderRadius: "10px", fontSize: "11px", background: t.background, color: t.color, border: `1px solid ${t.border}` };
};

// statusPill: the database's own state. Observability registration has its own column.
function statusPill(db) {
  if (db.deployed) return db.status === "running" ? <span style={pill("ok")}>Running</span> : <span style={pill("warn")}>Stopped</span>;
  if (db.direction === "push" && db.agentPending) return <span style={pill("info")}>Waiting for agent</span>;
  if (db.lastResult === "OK") return <span style={pill("ok")}>Connected</span>;
  if (db.lastResult) return <span style={pill("bad")}>Last check failed</span>;
  return <span style={pill("info")}>Not tested</span>;
}

export default function CustomerDatabasesPanel({ styles, onDemoRegistrationAction, onToolAction, isToolRunning, headerActions = null }) {
  const [rows, setRows] = useState([]);
  const [available, setAvailable] = useState(true);
  const [loadError, setLoadError] = useState("");
  const [form, setForm] = useState(EMPTY_FORM);
  // runshore-admin-panel: Customer administration is a normal collapsible panel (collapsed at first).
  const [adminCollapsed, setAdminCollapsed] = useCollapsed("runshore.collapse.customer.administration", true);
  const [formError, setFormError] = useState("");
  const [busy, setBusy] = useState("");
  const [result, setResult] = useState(null);
  const [nameTouched, setNameTouched] = useState(false);
  const [editing, setEditing] = useState("");
  const [infoOpen, setInfoOpen] = useState(""); // runshore-cdb-info: the row whose details are shown
  const [refreshing, setRefreshing] = useState(false);
  const [lastUpdated, setLastUpdated] = useState("");
  const [demoRegistrations, setDemoRegistrations] = useState({});
  const [drawerCollapsed, setDrawerCollapsed] = useState(false); // runshore-right-depth
  const [drawer, setDrawer] = useState(null); // database names open in the Registration panel
  const [regBusy, setRegBusy] = useState(false);
  const loadInFlight = useRef(false);
  const live = isLive(readAppMode());
  const [collapsed, setCollapsed] = useCollapsed(live ? "runshore.collapse.customerDatabases" : "runshore.collapse.runshoreDatabases");

  const load = useCallback(async (showRefreshing = false) => {
    if (loadInFlight.current) return;
    loadInFlight.current = true;
    if (showRefreshing) setRefreshing(true);
    try {
      const data = await listCustomerDatabases();
      const nextRows = Array.isArray(data.databases) ? data.databases : [];
      setRows(nextRows);
      setAvailable(true);
      setLoadError("");

      // Read registration state for each deployed DEMO database. Keep the
      // existing OBSERVE record authoritative for PMM on saved MySQL/PostgreSQL
      // DEMO rows; those records use the proven customer_db.sh workflow.
      const demoRows = nextRows.filter(isDemoRow);
      const registrationEntries = await Promise.all(demoRows.map(async (db) => {
        const toolEntries = await Promise.all(DEMO_COLLECTORS.map(async (tool) => {
          if (!tool.engines.includes(db.engine)) {
            return [tool.id, { status: "not_supported", reason: `${tool.label} does not support ${db.engine}.` }];
          }
          if (tool.id === "pmm" && usesSavedObservePMM(db)) {
            return [tool.id, { status: db.registered ? "registered" : "not_registered", reason: "Status follows the existing OBSERVE registration record." }];
          }
          try {
            const status = await getRegistrationStatus(db.engine, tool.id, demoScope(db));
            return [tool.id, { status: status.registered ? "registered" : "not_registered", reason: status.reason || "" }];
          } catch (error) {
            return [tool.id, { status: "unknown", reason: error instanceof Error ? error.message : String(error) }];
          }
        }));
        return [db.name, Object.fromEntries(toolEntries)];
      }));
      setDemoRegistrations(Object.fromEntries(registrationEntries));
      setLastUpdated(new Date().toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" }));
    } catch (error) {
      if (error instanceof ObserveNotAvailable) {
        setAvailable(false);
        setLoadError("");
      } else {
        setLoadError(error.message);
      }
    } finally {
      loadInFlight.current = false;
      if (showRefreshing) setRefreshing(false);
    }
  }, []);

  useEffect(() => {
    const initial = window.setTimeout(() => load(true), 0);
    const poller = window.setInterval(() => {
      if (document.visibilityState !== "hidden") load(false);
    }, 15000);
    const onInventoryRefresh = () => load(true);
    const onVisibility = () => {
      if (document.visibilityState === "visible") load(false);
    };
    window.addEventListener("dbplat:databases-refresh", onInventoryRefresh);
    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      window.clearTimeout(initial);
      window.clearInterval(poller);
      window.removeEventListener("dbplat:databases-refresh", onInventoryRefresh);
      document.removeEventListener("visibilitychange", onVisibility);
    };
  }, [load]);

  // The action running on this row ("Test", "Register", ...), or "".
  const busyOn = (name) => Object.keys(WORKING).find((verb) => busy === `${verb} ${name}`) || "";

  const update = (field) => (event) => {
    const raw = event.target.value;
    const value = field === "name" ? slug(raw) : raw;
    if (field === "name") setNameTouched(value !== "");
    setFormError("");
    setForm((current) => {
      const next = { ...current, [field]: value };
      if ((field === "customer" || field === "engine") && !nameTouched) {
        next.name = suggestName(next.customer, next.engine);
      }
      if (field === "engine") {
        const engine = ENGINES.find((e) => e.id === value);
        if (engine) next.port = String(engine.port);
      }
      if (field === "location" && value === "this") next.host = "";
      return next;
    });
  };

  const validate = () => {
    if (!form.customer.trim()) return "Enter the customer name.";
    if (!NAME_PATTERN.test(form.name)) return "Name: 2-41 characters, lower case letters, digits and dashes.";
    const port = Number(form.port);
    if (!Number.isInteger(port) || port < 1 || port > 65535) return "Enter a port between 1 and 65535.";
    if (form.direction === "pull" && form.location === "another" && !form.host.trim()) return "Enter the host name or IP address.";
    if (form.engine === "postgresql" && !form.database.trim()) return "Enter the database the application uses (for example django): RunShore reads its statement statistics there.";
    if (!form.user.trim()) return "Enter the monitoring account.";
    if (!form.password && !editing) return "Enter the monitoring account's password.";
    return "";
  };

  const run = async (label, action) => {
    setBusy(label);
    setResult(null);
    try {
      const data = await action();
      setResult({ ok: true, title: label, lines: data.checks || data.lines || [], message: data.message || "" });
      await load();
    } catch (error) {
      setResult({ ok: false, title: label, lines: error.checks || [], message: error.message });
    } finally {
      setBusy("");
    }
  };

  // statesFor: each observability tool's registration state for one database.
  // Customer databases keep the OBSERVE record (PMM); DEMO databases ask the shared pipeline.
  const statesFor = (db) => {
    if (isDemoRow(db)) return demoRegistrations[db.name] || {};
    // runshore-cdb-tools: PMM keeps its own flag; other tools are listed in db.tools
    const reason = db.lastChecked ? `Last checked ${db.lastChecked}` : "";
    return {
      pmm: { status: db.registered ? "registered" : "not_registered", reason },
      newrelic: { status: db.tools?.newrelic ? "registered" : "not_registered", reason },
      splunk: { status: db.tools?.splunk ? "registered" : "not_registered", reason }, // runshore-cdb-splunk
    };
  };

  // runshore-tool-guard-v1: is the tool running (true / false / null = unknown on this screen),
  // and is any database on this screen registered with it (then Stop is not offered).
  const toolRunning = (id) => (typeof isToolRunning === "function" ? Boolean(isToolRunning(id)) : null);
  const toolInUse = (id) => rows.some((db) => statesFor(db)?.[id]?.status === "registered");
  // runshore-obs-left: the Actions column only when some row has actions (customer rows; LIVE always).
  const showActions = live || rows.some((db) => !isDemoRow(db));
  const executeToolAction = async (tool, action) => {
    if (typeof onToolAction !== "function") return { ok: false, message: "Starting and stopping tools is not available on this screen." };
    const status = await onToolAction({ tool: tool.id, action });
    if (status === "in_use") return { ok: false, message: `${tool.label} is still in use by a registered database (any workspace). Unregister it first, then stop ${tool.label}.` }; // runshore-shared-tools (G6)
    if (status === "success") return { ok: true, message: `${tool.label} ${action === "Start" ? "started" : "stopped"}. Full output is in the Activity log.` };
    return { ok: false, message: status === "busy" ? "Another RunShore operation is already running. Wait for it to finish." : `Finished with status ${status || "unknown"}. See the Activity log.` };
  };

  // executeRegistration runs one Test / Register / Unregister for one tool on one database,
  // through the path that workspace already uses, and reports the result to the panel.
  const executeRegistration = async (db, tool, action) => {
    try {
      if (action === "Register" && toolRunning(tool.id) === false) {
        return { ok: false, message: `${tool.label} is not running. Start it first.` };
      }
      const customerRow = !isDemoRow(db);
      if (customerRow && !["pmm", "newrelic"].includes(tool.id)) { // runshore-cdb-tools: PMM and New Relic have adapters
        return { ok: false, message: `${tool.label} registration for customer databases is not available yet.` };
      }
      if (customerRow || (tool.id === "pmm" && usesSavedObservePMM(db))) {
        const data = action === "Test"
          ? await testCustomerDatabase(db.name, tool.id)
          : action === "Register"
            ? await registerCustomerDatabase(db.name, tool.id)
            : await unregisterCustomerDatabase(db.name, tool.id);
        return { ok: true, lines: data.checks || [], message: data.message || "" };
      }
      if (typeof onDemoRegistrationAction !== "function") {
        return { ok: false, message: "Registration is not connected on this screen. Reload the page; if it persists, report it." };
      }
      const status = await onDemoRegistrationAction({ database: db.engine, tool: tool.id, action });
      if (status !== "success") {
        return { ok: false, message: status === "busy" ? "Another RunShore operation is already running. Wait for it to finish." : `Finished with status ${status || "unknown"}. See the Activity log.` };
      }
      return { ok: true, message: "Full output is in the Activity log." };
    } catch (error) {
      return { ok: false, lines: error?.checks || [], message: error instanceof Error ? error.message : String(error) };
    }
  };

  const drawerDbs = (drawer || []).map((n) => rows.find((r) => r.name === n)).filter(Boolean);

  const save = () => {
    const problem = validate();
    if (problem) {
      setFormError(problem);
      return;
    }
    run("Save", async () => {
      const data = editing
        ? await editCustomerDatabase(editing, { customer: form.customer, location: form.location, host: form.host, port: Number(form.port), database: form.database, user: form.user, password: form.password })
        : await addCustomerDatabase({ ...form, port: Number(form.port) });
      setForm(EMPTY_FORM);
      setNameTouched(false);
      setEditing("");
      return data;
    });
  };

  const startEdit = (db) => {
    setAdminCollapsed(false);
    setEditing(db.name);
    setNameTouched(true);
    setFormError("");
    setForm({ customer: db.customer, name: db.name, engine: db.engine, direction: db.direction, location: db.location, host: db.host || "", port: String(db.port), database: db.database || "", user: db.user, password: "" });
  };

  const cancelEdit = () => {
    setEditing("");
    setNameTouched(false);
    setFormError("");
    setForm(EMPTY_FORM);
  };

  // runshore-cdb-table-pro: one list drives the header, the widths and each column's alignment.
  const columns = [
    ...(live ? [] : [{ h: "Owner", w: "9%", a: "center" }]),
    { h: "Customer", w: live ? "14%" : "11%", a: "center" },
    { h: "Name", w: live ? "21%" : "19%", a: "center" },
    { h: "Engine", w: "14%", a: "center" },
    { h: "Status", w: "13%", a: "center" },
    { h: "Observability", w: "13%", a: "center" },
    ...(showActions ? [{ h: "Actions", w: live ? "16%" : "13%", a: "center" }] : []),
    { h: "Info", w: "9%", a: "center" }, // runshore-cdb-info: details behind one button, last column
  ];
  // runshore-cdb-info: Direction, Address and Last checked moved off the table, behind Info.
  const infoFields = (db) => [
    ["Direction", db.deployed ? "RunShore deployed" : db.direction === "push" ? "Customer sends" : "RunShore connects"],
    ["Address", db.deployed
      ? `${db.where === "docker" ? "Docker" : "Kubernetes"} · ${db.host}`
      : `${db.location === "this" ? `This machine${db.address ? ` (${db.address.split(":")[0]})` : ""}` : db.host}:${db.port}`],
    ...(db.database ? [["Database", db.database]] : []),
    ...(db.user ? [["Account", db.user]] : []),
    ["Observability", (() => {
      const st = statesFor(db) || {};
      const on = [["pmm", "PMM"], ["newrelic", "New Relic"], ["splunk", "Splunk"]].filter(([id]) => st[id]?.status === "registered").map(([, label]) => label);
      return on.length ? on.join(", ") : "Not registered";
    })()],
    ["Last checked", db.lastChecked || "-"],
  ];
  const infoButton = (db) => {
    const open = infoOpen === db.name;
    return (
      <button type="button" title="Direction, address, account, observability, last checked" aria-label={`Info for ${db.name}`}
        aria-expanded={open} onClick={() => setInfoOpen(open ? "" : db.name)}
        style={open ? { ...btn, borderColor: "#79B8FF", color: "#79B8FF" } : btn}>Info</button>
    );
  };

  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};

  // runshore-two-columns: CUSTOMER -- databases | right column: Add database, then registration (Manage).
  const registrationDrawer = drawer && drawerDbs.length > 0 ? (
        <RegistrationDrawer
          key={drawer.join(",")}
          styles={styles}
          dbs={drawerDbs}
          statesFor={statesFor}
          isCustomer={live}
          execute={executeRegistration}
          toolRunning={toolRunning}
          toolInUse={toolInUse}
          onToolAction={executeToolAction}
          onBusy={setRegBusy}
          onDone={() => load(true)}
          onClose={() => setDrawer(null)}
          fill={live}
          collapsed={live ? drawerCollapsed : undefined}
          onToggle={live ? () => { if (drawerCollapsed) setAdminCollapsed(true); setDrawerCollapsed(!drawerCollapsed); } : undefined}
        />
  ) : null;
  return (
    <div className={live ? "runshore-observe-connect rs-cols" : "runshore-observe-connect"} style={live
      ? { display: "grid", gridTemplateColumns: TWO_COLUMNS, gap: "16px", alignItems: "start" }
      : { display: "flex", flexDirection: "column", gap: "16px" }}>
      <style>{`.runshore-observe-connect input::placeholder { color: #6B7280; font-style: italic; } .rs-cdb-table th, .rs-cdb-table td { padding-left: 16px !important; padding-right: 16px !important; vertical-align: middle; } .rs-cdb-table tbody td { padding-top: 9px !important; padding-bottom: 9px !important; } ${PULSE_CSS}`}</style>
      <div style={{ display: "flex", flexDirection: "column", gap: "16px", minWidth: 0, gridColumn: 1, gridRow: 1 }}>
      {!available && (
        <div style={{ ...pill("info"), borderRadius: "6px", padding: "10px 12px", lineHeight: 1.6 }}>
          This screen is ready, but this RunShore version cannot store or register customer databases yet.
          That arrives in the next update (pull connections first, for MySQL).
        </div>
      )}
      {loadError && <div style={{ ...pill("bad"), borderRadius: "6px", padding: "10px 12px" }}>{loadError}</div>}

      <section style={panel}>
        {/* runshore-collapse-end: title | Last updated + Refresh | chevron at the right edge (same as every panel) */}
        <div onClick={headerToggle(() => setCollapsed(!collapsed))} style={{ ...header, display: "grid", gridTemplateColumns: "minmax(0, 1fr) auto auto", alignItems: "center", gap: "10px", height: "42px", boxSizing: "border-box", cursor: "pointer" }}>
          {/* runshore-panel-heights: one line, 42px like every other panel header -- title, then the note cut short with "…" */}
          <div style={{ display: "flex", alignItems: "baseline", gap: "10px", minWidth: 0, whiteSpace: "nowrap" }}>
            <h3 style={{ ...title, flex: "0 0 auto" }}>{live ? "Customer databases" : "RunShore databases"}</h3>
            <span title={live ? "RunShore never changes customer data." : "Deployed by RunShore for the demo. Safe to change."} style={{ color: "#A4AAB3", fontSize: "11px", minWidth: 0, overflow: "hidden", textOverflow: "ellipsis" }}>{live ? "RunShore never changes customer data." : "Deployed by RunShore for the demo. Safe to change."}{collapsed ? ` · ${rows.length} ${rows.length === 1 ? "database" : "databases"}` : ""}</span>
          </div>
          <div style={{ display: "flex", alignItems: "center", justifyContent: "flex-end", gap: "10px", whiteSpace: "nowrap" }}>
            {/* runshore-ops-actions: DEMO puts Operations Console / Workloads / Run Diagnostics here; "Last updated" then moves to Refresh's hover text */}
            {headerActions}
            {!headerActions && <span aria-live="polite" style={{ color: "#A4AAB3", fontSize: "10px" }}>Last updated: {lastUpdated || "not yet"}</span>}
            <button type="button" aria-label="Refresh database inventory" title={`Last updated: ${lastUpdated || "not yet"}`} style={{ ...(refreshing ? btnWorking : btn), height: "26px", padding: "0 10px", boxSizing: "border-box" }} disabled={refreshing} onClick={() => load(true)}>
              {refreshing ? "Refreshing..." : "Refresh"}
            </button>
          </div>
          <CollapseButton collapsed={collapsed} onToggle={() => setCollapsed(!collapsed)} label="the databases table" />
        </div>
        {/* runshore-obs-left: DEMO rows have no row actions (Deploy / Destroy are in the DATABASE panel), so the column only shows when a customer row is listed */}
        {!collapsed && (<div style={{ overflowX: "auto" }}>
          <table className="rs-cdb-table" style={{ width: "100%", tableLayout: "fixed", borderCollapse: "collapse", fontSize: "11px", textAlign: "center" }}>
            {/* runshore-cdb-table-pro: fixed column widths; each title aligned like its values */}
            <colgroup>
              {columns.map((c) => <col key={c.h} style={{ width: c.w }} />)}
            </colgroup>
            <thead>
              <tr style={{ color: "#A4AAB3", textAlign: "center" }}>
                {columns.map((c) => (
                  <th key={c.h} style={{ padding: "9px 16px", fontWeight: 500, whiteSpace: "nowrap", textAlign: c.a, borderBottom: "1px solid #313742" }}>{c.h}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {rows.length === 0 && (
                <tr>
                  <td colSpan={columns.length} style={{ padding: "14px 8px", color: "#A4AAB3", borderTop: "1px solid #313742" }}>
                    {live ? "No customer databases yet. Add one with Add database on the right." : "No demo databases yet. Deploy one with the Platform buttons above."}
                  </td>
                </tr>
              )}
              {rows.map((db) => (
                <React.Fragment key={db.name}>
                <tr style={{ borderTop: "1px solid #313742", background: (drawer && drawer.includes(db.name)) || infoOpen === db.name ? "#1B2433" : "transparent" }}>
                  {!live && <td style={{ padding: "7px 6px" }}><ContextBadge db={db} /></td>}
                  <td style={{ padding: "7px 6px" }}>{db.customer}</td>
                  <td style={{ padding: "7px 6px" }}>{db.name}</td>
                  <td style={{ padding: "7px 6px" }}>{((ENGINES.find((e) => e.id === db.engine) || {}).label || db.engine).replace(" (coming)", "")}</td>
                  <td style={{ padding: "7px 6px", textAlign: "center" }}>{statusPill(db)}</td>
                  <td style={{ padding: "5px 6px", textAlign: "center" }}>
                    <RegistrationCell db={db} states={statesFor(db)} toolRunning={toolRunning} isCustomer={!isDemoRow(db)} disabled={regBusy || Boolean(busy)} onOpen={() => { setDrawer([db.name]); setDrawerCollapsed(false); setAdminCollapsed(true); }} />
                  </td>
                  {showActions && <td style={{ padding: "7px 6px", textAlign: "center" }}>
                    {isDemoRow(db) ? (
                      <span style={{ color: "#A4AAB3" }}>{db.deployed ? "Deploy and destroy below" : "-"}</span>
                    ) : (
                    <div style={{ display: "flex", gap: "6px", flexWrap: "wrap", justifyContent: "center" }}>
                      <button type="button" title="Test the connection and the monitoring account (read only)" style={busyOn(db.name) === "Test" ? btnWorking : btn} disabled={Boolean(busy) || regBusy} onClick={() => run(`Test ${db.name}`, () => testCustomerDatabase(db.name))}>{busyOn(db.name) === "Test" ? WORKING.Test : "Test connection"}</button>
                      {!db.registered && !Object.values(db.tools || {}).some(Boolean) && (
                        <button type="button" style={btn} disabled={Boolean(busy) || regBusy} onClick={() => startEdit(db)}>Edit</button>
                      )}
                      {!db.registered && !Object.values(db.tools || {}).some(Boolean) && (
                        <button type="button" style={busyOn(db.name) === "Remove" ? btnWorking : btnStop} disabled={Boolean(busy) || regBusy} onClick={() => run(`Remove ${db.name}`, async () => { const r = await removeCustomerDatabase(db.name); if (editing === db.name) cancelEdit(); return r; })}>{busyOn(db.name) === "Remove" ? WORKING.Remove : "Remove"}</button>
                      )}
                    </div>
                    )}
                  </td>}
                  <td style={{ padding: "7px 6px", textAlign: "center" }}>{infoButton(db)}</td>
                </tr>
                {infoOpen === db.name && (
                  <tr style={{ background: "#1B2433" }}>
                    <td colSpan={columns.length} style={{ padding: "6px 12px 10px" }}>
                      <div style={{ display: "flex", flexWrap: "wrap", gap: "6px 24px", justifyContent: "flex-start", textAlign: "left" }}>
                        {infoFields(db).map(([k, v]) => (
                          <span key={k} style={{ color: "#A4AAB3" }}>{k}: <span style={{ color: "#E3E7EC", fontFamily: k === "Address" ? "var(--font-mono, monospace)" : undefined }}>{v}</span></span>
                        ))}
                      </div>
                    </td>
                  </tr>
                )}
                </React.Fragment>
              ))}
            </tbody>
          </table>
        </div>)}
      </section>

      {!live && registrationDrawer}

      {result && (
        <section style={{ ...panel, padding: "10px 12px", fontFamily: "var(--font-mono, monospace)", fontSize: "11px", lineHeight: 1.9 }}>
          {/* runshore-result-clear: the result box can be dismissed */}
          <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: "10px", fontFamily: "var(--font-sans)" }}>
            <span style={{ color: result.ok ? "#56D364" : "#F28B82" }}>{result.title}: {result.ok ? "done" : "failed"}</span>
            <button type="button" style={btn} title="Clear this result" onClick={() => setResult(null)}>Clear</button>
          </div>
          {result.lines.map((line, i) => (
            <div key={i}>
              <span style={{ color: line.status === "PASS" ? "#56D364" : line.status === "WARN" ? "#E3B341" : "#F28B82" }}>{line.status}</span>{"  "}{line.text}
            </div>
          ))}
          {result.message && <div style={{ color: "#C9CED5", whiteSpace: "pre-wrap" }}>{result.message}</div>}
        </section>
      )}

      </div>
      {live && (
        <div style={{ gridColumn: 2, gridRow: 1, display: "flex", flexDirection: "column", gap: "16px", minWidth: 0, overflowY: "hidden" }}>
          {/* runshore-right-depth: Add database and Registration are one accordion; the open one fills the column and scrolls inside */}
          {live && (<CollapsibleSection id="customer.administration" collapsed={adminCollapsed} onToggle={() => { if (adminCollapsed) setDrawerCollapsed(true); setAdminCollapsed(!adminCollapsed); }} style={{ ...panel, flex: adminCollapsed ? "0 0 auto" : "1 1 0", minHeight: 0, overflowY: "auto" }}>
              <div style={{ ...header, position: "sticky", top: 0, zIndex: 1, flexShrink: 0 }}>
                <h3 style={title}>{editing ? `Edit ${editing}` : "Add database"}</h3>
                {editing && <span style={{ color: "#A4AAB3", fontSize: "11px" }}>Name, engine and direction stay the same</span>}
              </div>
              <div style={{ padding: "14px 12px", display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(240px, 1fr))", gap: "12px 16px" }}>
                <label style={label}>Customer<input style={styles?.formSelect} value={form.customer} onChange={update("customer")} placeholder="for example acme" /></label>
                <label style={label}>Name in RunShore<input style={styles?.formSelect} value={form.name} onChange={update("name")} placeholder="filled in from Customer and Engine" disabled={Boolean(editing)} /></label>
                <label style={label}>Engine
                  <select style={styles?.formSelect} value={form.engine} onChange={update("engine")} disabled={Boolean(editing)}>
                    {ENGINES.map((e) => <option key={e.id} value={e.id}>{e.label}</option>)}
                  </select>
                </label>
                <label style={label}>Direction
                  <select style={styles?.formSelect} value={form.direction} onChange={update("direction")} disabled={Boolean(editing)}>
                    <option value="pull">RunShore connects to it (pull)</option>
                    <option value="push">Customer sends to RunShore (push, coming)</option>
                  </select>
                </label>
                {form.direction === "pull" && (
                  <label style={label}>Location
                    <select style={styles?.formSelect} value={form.location} onChange={update("location")}>
                      <option value="this">This machine</option>
                      <option value="another">Another machine</option>
                    </select>
                  </label>
                )}
                {form.direction === "pull" && form.location === "another" && (
                  <label style={label}>Host name or IP address<input style={styles?.formSelect} value={form.host} onChange={update("host")} placeholder="for example 192.0.2.10" /></label>
                )}
                <label style={label}>Port<input style={styles?.formSelect} value={form.port} onChange={update("port")} inputMode="numeric" /></label>
                {form.engine === "postgresql" && (
                  <label style={label}>Database<input style={styles?.formSelect} value={form.database} onChange={update("database")} placeholder="the application's database, for example django" autoComplete="off" /></label>
                )}
                <label style={label}>Monitoring account (cannot change data)<input style={styles?.formSelect} value={form.user} onChange={update("user")} autoComplete="off" /></label>
                <label style={label}>Password<input style={styles?.formSelect} type="password" value={form.password} onChange={update("password")} autoComplete="new-password" placeholder={editing ? "leave empty to keep the current password" : ""} /></label>
              </div>
              <div style={{ padding: "0 12px 14px", color: "#A4AAB3", fontSize: "11px", lineHeight: 1.6 }}>
                {form.direction === "pull" && form.engine === "sybase"
                  ? "RunShore tests the login from this machine (FreeTDS tsql), checks the login has mon_role only (no sa_role, sso_role or oper_role), and reads whether monitoring and SSL are on in ASE. Sybase ASE is monitored by New Relic and Splunk; PMM does not support it."
                  : form.direction === "pull"
                  ? `RunShore tests the connection from inside its cluster over TLS (a database without TLS is refused), checks the account cannot change data, then registers it with PMM (query examples off, so real values are not kept).${form.engine === "postgresql" ? " The account needs LOGIN and pg_monitor only." : form.engine === "mongodb" ? " The account needs Percona's monitoring roles only: pmmMonitor, read on local, clusterMonitor (and directShardOperations on 8.0+)." : form.engine === "mysql" ? " The account needs SELECT, PROCESS, REPLICATION CLIENT and RELOAD only." : ""}`
                  : "RunShore creates a customer agent pack. The customer runs one command on the database host; the agent connects out to RunShore over HTTPS. Their database port is never opened."}
              </div>
              <div style={{ padding: "10px 12px", borderTop: "1px solid #313742", display: "flex", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
                {formError && <span style={{ color: "#F28B82", fontSize: "11px" }}>{formError}</span>}
                <span style={{ flex: 1 }} />
                <button type="button" style={{ ...btn, opacity: 0.6 }} title="Arrives with the backend update" onClick={() => setFormError("Find databases on this host arrives with the backend update.")}>Find databases on this host</button>
                {editing && <button type="button" style={btn} onClick={cancelEdit}>Cancel</button>}
                <button type="button" style={busy === "Save" ? btnWorking : btnMain} disabled={Boolean(busy)} onClick={save}>{busy === "Save" ? "Saving..." : editing ? "Save changes" : "Save"}</button>
              </div>
            </CollapsibleSection>)}
          {registrationDrawer}
        </div>
      )}
    </div>
  );
}
