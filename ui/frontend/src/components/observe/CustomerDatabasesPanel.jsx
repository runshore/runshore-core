// dbplat-observe-connect: OBSERVE > Connect, and OBSERVE ADMIN.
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
} from "./observeApi";
import { isLive, readAppMode } from "./observeMode";
import ContextBadge from "./ContextBadge";

const ENGINES = [
  { id: "mysql", label: "MySQL", port: 3306, short: "mysql" },
  { id: "postgresql", label: "PostgreSQL", port: 5432, short: "pg" },
  { id: "mongodb", label: "MongoDB (coming)", port: 27017, short: "mongo" },
  { id: "sybase", label: "Sybase ASE (coming)", port: 5000, short: "ase" },
];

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
  background: "#272C36", color: "#E3E7EC", fontSize: "12px", fontWeight: 500, cursor: "pointer",
  fontFamily: "var(--font-sans)",
};
const btnMain = { ...btn, background: "#1F6FEB", borderColor: "#2F81F7", color: "#FFFFFF" };
// While an action runs, only the pressed button pulses and names the action ("Registering...").
// The Status column stays as it is until the action has finished (then the list is reloaded).
const WORKING = { Test: "Testing...", Register: "Registering...", Unregister: "Unregistering...", Remove: "Removing...", Save: "Saving..." };
const PULSE_CSS = "@keyframes rsObservePulse{0%,100%{opacity:1}50%{opacity:.4}}";
const pulse = { animation: "rsObservePulse 1.2s ease-in-out infinite" };
const btnWorking = { ...btn, background: "#1F2A3A", borderColor: "#2E4A66", color: "#79B8FF", cursor: "wait", opacity: 1, ...pulse };
const label = { display: "flex", flexDirection: "column", gap: "5px", fontSize: "12px", color: "#A4AAB3" };
const pill = (tone) => {
  const tones = {
    ok: { background: "#12261E", color: "#56D364", border: "#1F5133" },
    warn: { background: "#2D2410", color: "#E3B341", border: "#5C4813" },
    bad: { background: "#2D1517", color: "#F28B82", border: "#6B2C2F" },
    info: { background: "#1F2A3A", color: "#79B8FF", border: "#2E4A66" },
  };
  const t = tones[tone] || tones.info;
  return { display: "inline-block", padding: "2px 8px", borderRadius: "10px", fontSize: "12px", background: t.background, color: t.color, border: `1px solid ${t.border}` };
};

function statusPill(db) {
  if (db.deployed) return db.status === "running" ? <span style={pill("ok")}>Running</span> : <span style={pill("warn")}>Stopped</span>;
  if (db.registered) return <span style={pill("ok")}>Registered</span>;
  if (db.direction === "push" && db.agentPending) return <span style={pill("info")}>Waiting for agent</span>;
  return <span style={pill("warn")}>Not registered</span>;
}

export default function CustomerDatabasesPanel({ styles }) {
  const [rows, setRows] = useState([]);
  const [available, setAvailable] = useState(true);
  const [loadError, setLoadError] = useState("");
  const [form, setForm] = useState(EMPTY_FORM);
  const [formError, setFormError] = useState("");
  const [busy, setBusy] = useState("");
  const [result, setResult] = useState(null);
  const [nameTouched, setNameTouched] = useState(false);
  const [editing, setEditing] = useState("");
  const [refreshing, setRefreshing] = useState(false);
  const [lastUpdated, setLastUpdated] = useState("");
  const loadInFlight = useRef(false);
  const live = isLive(readAppMode());

  const load = useCallback(async (showRefreshing = false) => {
    if (loadInFlight.current) return;
    loadInFlight.current = true;
    if (showRefreshing) setRefreshing(true);
    try {
      const data = await listCustomerDatabases();
      setRows(Array.isArray(data.databases) ? data.databases : []);
      setAvailable(true);
      setLoadError("");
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

  const panel = styles?.panel || {};
  const header = styles?.panelHeader || {};
  const title = styles?.panelTitle || {};

  return (
    <div className="runshore-observe-connect" style={{ display: "flex", flexDirection: "column", gap: "16px" }}>
      <style>{`.runshore-observe-connect input::placeholder { color: #6B7280; font-style: italic; } ${PULSE_CSS}`}</style>
      {!available && (
        <div style={{ ...pill("info"), borderRadius: "6px", padding: "10px 12px", lineHeight: 1.6 }}>
          This screen is ready, but this RunShore version cannot store or register customer databases yet.
          That arrives in the next update (pull connections first, for MySQL).
        </div>
      )}
      {loadError && <div style={{ ...pill("bad"), borderRadius: "6px", padding: "10px 12px" }}>{loadError}</div>}

      <section style={panel}>
        <div style={{ ...header, justifyContent: "space-between", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
          <div style={{ display: "flex", flexDirection: "column", gap: "2px" }}>
            <h3 style={title}>{live ? "Customer databases" : "RunShore databases"}</h3>
            <span style={{ color: "#A4AAB3", fontSize: "12px" }}>{live ? "RunShore never changes customer data." : "Deployed by RunShore for the demo. Safe to change."}</span>
          </div>
          <div style={{ display: "flex", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
            <span aria-live="polite" style={{ color: "#A4AAB3", fontSize: "11px" }}>Last updated: {lastUpdated || "not yet"}</span>
            <button type="button" aria-label="Refresh database inventory" style={refreshing ? btnWorking : btn} disabled={refreshing} onClick={() => load(true)}>
              {refreshing ? "Refreshing..." : "Refresh"}
            </button>
          </div>
        </div>
        <div style={{ overflowX: "auto" }}>
          <table style={{ width: "100%", minWidth: "880px", borderCollapse: "collapse", fontSize: "12px" }}>
            <thead>
              <tr style={{ color: "#A4AAB3", textAlign: "left" }}>
                {["Owner", "Customer", "Name", "Engine", "Direction", "Address", "Status", "Last checked", "Actions"].map((h) => (
                  <th key={h} style={{ padding: "8px 12px", fontWeight: 500 }}>{h}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {rows.length === 0 && (
                <tr>
                  <td colSpan={9} style={{ padding: "14px 12px", color: "#A4AAB3", borderTop: "1px solid #313742" }}>
                    {live ? "No customer databases yet. Add one below." : "No demo databases yet. Deploy one with Deploy or destroy, below."}
                  </td>
                </tr>
              )}
              {rows.map((db) => (
                <tr key={db.name} style={{ borderTop: "1px solid #313742" }}>
                  <td style={{ padding: "9px 12px" }}><ContextBadge db={db} /></td>
                  <td style={{ padding: "9px 12px" }}>{db.customer}</td>
                  <td style={{ padding: "9px 12px" }}>{db.name}</td>
                  <td style={{ padding: "9px 12px" }}>{((ENGINES.find((e) => e.id === db.engine) || {}).label || db.engine).replace(" (coming)", "")}</td>
                  <td style={{ padding: "9px 12px" }}>{db.deployed ? "RunShore deployed" : db.direction === "push" ? "Customer sends" : "RunShore connects"}</td>
                  <td style={{ padding: "9px 12px", fontFamily: "var(--font-mono, monospace)" }}>
                    {db.deployed
                      ? `${db.where === "docker" ? "Docker" : "Kubernetes"} · ${db.host}`
                      : `${db.location === "this" ? `This machine${db.address ? ` (${db.address.split(":")[0]})` : ""}` : db.host}:${db.port}`}
                  </td>
                  <td style={{ padding: "9px 12px" }}>{statusPill(db)}</td>
                  <td style={{ padding: "9px 12px", color: "#A4AAB3" }}>{db.lastChecked || "-"}</td>
                  <td style={{ padding: "9px 12px" }}>
                    {db.deployed ? (
                      <span style={{ color: "#A4AAB3" }}>Deploy and destroy below</span>
                    ) : (
                    <div style={{ display: "flex", gap: "6px", flexWrap: "wrap" }}>
                      <button type="button" style={busyOn(db.name) === "Test" ? btnWorking : btn} disabled={Boolean(busy)} onClick={() => run(`Test ${db.name}`, () => testCustomerDatabase(db.name))}>{busyOn(db.name) === "Test" ? WORKING.Test : "Test"}</button>
                      {db.registered ? (
                        <button type="button" style={busyOn(db.name) === "Unregister" ? btnWorking : btn} disabled={Boolean(busy)} onClick={() => run(`Unregister ${db.name}`, () => unregisterCustomerDatabase(db.name))}>{busyOn(db.name) === "Unregister" ? WORKING.Unregister : "Unregister"}</button>
                      ) : (
                        <button type="button" style={busyOn(db.name) === "Register" ? btnWorking : btn} disabled={Boolean(busy)} onClick={() => run(`Register ${db.name}`, () => registerCustomerDatabase(db.name))}>{busyOn(db.name) === "Register" ? WORKING.Register : "Register"}</button>
                      )}
                      {!db.registered && (
                        <button type="button" style={btn} disabled={Boolean(busy)} onClick={() => startEdit(db)}>Edit</button>
                      )}
                      {!db.registered && (
                        <button type="button" style={busyOn(db.name) === "Remove" ? btnWorking : btn} disabled={Boolean(busy)} onClick={() => run(`Remove ${db.name}`, () => removeCustomerDatabase(db.name))}>{busyOn(db.name) === "Remove" ? WORKING.Remove : "Remove"}</button>
                      )}
                    </div>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {result && (
        <section style={{ ...panel, padding: "10px 12px", fontFamily: "var(--font-mono, monospace)", fontSize: "12px", lineHeight: 1.9 }}>
          <div style={{ color: result.ok ? "#56D364" : "#F28B82", fontFamily: "var(--font-sans)" }}>
            {result.title}: {result.ok ? "done" : "failed"}
          </div>
          {result.lines.map((line, i) => (
            <div key={i}>
              <span style={{ color: line.status === "PASS" ? "#56D364" : line.status === "WARN" ? "#E3B341" : "#F28B82" }}>{line.status}</span>{"  "}{line.text}
            </div>
          ))}
          {result.message && <div style={{ color: "#C9CED5", whiteSpace: "pre-wrap" }}>{result.message}</div>}
        </section>
      )}

      {live && (<section style={panel}>
          <div style={header}>
            <h3 style={title}>{editing ? `Edit ${editing}` : "Add database"}</h3>
            {editing && <span style={{ color: "#A4AAB3", fontSize: "12px" }}>Name, engine and direction stay the same</span>}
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
          <div style={{ padding: "0 12px 14px", color: "#A4AAB3", fontSize: "12px", lineHeight: 1.6 }}>
            {form.direction === "pull"
              ? `RunShore tests the connection from inside its cluster${form.engine === "postgresql" ? " over TLS (a database without TLS is refused)" : ""}, checks the account cannot change data, then registers it with PMM (query examples off, so real values are not kept).${form.engine === "postgresql" ? " The account needs LOGIN and pg_monitor only." : ""}`
              : "RunShore creates a customer agent pack. The customer runs one command on the database host; the agent connects out to RunShore over HTTPS. Their database port is never opened."}
          </div>
          <div style={{ padding: "10px 12px", borderTop: "1px solid #313742", display: "flex", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
            {formError && <span style={{ color: "#F28B82", fontSize: "12px" }}>{formError}</span>}
            <span style={{ flex: 1 }} />
            <button type="button" style={{ ...btn, opacity: 0.6 }} title="Arrives with the backend update" onClick={() => setFormError("Find databases on this host arrives with the backend update.")}>Find databases on this host</button>
            {editing && <button type="button" style={btn} onClick={cancelEdit}>Cancel</button>}
            <button type="button" style={busy === "Save" ? btnWorking : btnMain} disabled={Boolean(busy)} onClick={save}>{busy === "Save" ? "Saving..." : editing ? "Save changes" : "Save"}</button>
          </div>
        </section>)}
    </div>
  );
}
