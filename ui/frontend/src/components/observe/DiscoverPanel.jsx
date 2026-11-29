// dbplat-observe-discover: Customer Integration > Discover.
// A read-only inventory of a customer database, read from its system catalogues:
// server settings, schemas, largest tables, tables without a primary key, and
// accounts (user@host only). Nothing in the customer database is changed.
import CollapsibleSection from "../shared/CollapsibleSection"; // runshore-collapse-panels
import { useCallback, useEffect, useState } from "react";
import { discoverCustomerDatabase, getCustomerDatabaseDiscovery, listCustomerDatabases } from "./observeApi";
import { dbOptionLabel } from "./dbContext";

const btn = {
  height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #484F5A",
  background: "#272C36", color: "#E3E7EC", fontSize: "11px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)",
};
const btnMain = { ...btn, background: "#246B52", borderColor: "#347D63", color: "#FFFFFF" };
const cell = { padding: "7px 12px", borderTop: "1px solid #313742" };
const head = { padding: "7px 12px", fontWeight: 500, color: "#A4AAB3", textAlign: "left" };
const num = { ...cell, textAlign: "right", fontVariantNumeric: "tabular-nums" };
const card = { background: "#262B34", border: "1px solid #313742", borderRadius: "6px", padding: "10px 12px", minWidth: 0 };

const fmtMb = (v) => (v === null || v === undefined ? "-" : `${Number(v).toLocaleString(undefined, { maximumFractionDigits: 2 })} MB`);
const fmtInt = (v) => (v === null || v === undefined ? "-" : Math.round(Number(v)).toLocaleString());
const fmtUptime = (s) => {
  const sec = Math.round(Number(s) || 0);
  const d = Math.floor(sec / 86400), h = Math.floor((sec % 86400) / 3600), m = Math.floor((sec % 3600) / 60);
  return d ? `${d} d ${h} h` : h ? `${h} h ${m} min` : `${m} min`;
};
const onOff = (v) => (String(v) === "1" ? "ON" : String(v) === "0" ? "OFF" : String(v));

function Section({ styles, title, note, children }) {
  return (
    <CollapsibleSection id={`discover.${title}`} style={styles?.panel || {}}>
      <div style={styles?.panelHeader || {}}>
        <h3 style={styles?.panelTitle || {}}>{title}</h3>
        {note && <span style={{ color: "#A4AAB3", fontSize: "11px" }}>{note}</span>}
      </div>
      <div style={{ overflowX: "auto" }}>{children}</div>
    </CollapsibleSection>
  );
}

export default function DiscoverPanel({ styles }) {
  const [databases, setDatabases] = useState([]);
  const [selected, setSelected] = useState("");
  const [discovery, setDiscovery] = useState(null);
  const [message, setMessage] = useState("");
  const [notice, setNotice] = useState(false); // a 409 answer is a notice ("not available yet"), not an error
  const [checks, setChecks] = useState([]);
  const [busy, setBusy] = useState(false);

  const loadSaved = useCallback(async (name) => {
    setDiscovery(null);
    setChecks([]);
    setMessage(""); setNotice(false);
    if (!name) return;
    try {
      const data = await getCustomerDatabaseDiscovery(name);
      setDiscovery(data.discovery || null);
    } catch (error) {
      if (error.status !== 404) { setMessage(error.message); setNotice(error.status === 409); } // 404 here just means "not read yet"
    }
  }, []);

  useEffect(() => {
    const timer = setTimeout(async () => {
      try {
        const data = await listCustomerDatabases();
        const list = Array.isArray(data.databases) ? data.databases : [];
        setDatabases(list);
        if (list.length) {
          setSelected(list[0].name);
          loadSaved(list[0].name);
        }
      } catch (error) {
        setMessage(error.message); setNotice(error.status === 409);
      }
    }, 0);
    return () => clearTimeout(timer);
  }, [loadSaved]);

  const run = async () => {
    if (!selected) return;
    setBusy(true);
    setMessage(""); setNotice(false);
    setChecks([]);
    try {
      const data = await discoverCustomerDatabase(selected);
      setDiscovery(data.discovery || null);
      setChecks(data.checks || []);
    } catch (error) {
      setMessage(error.message); setNotice(error.status === 409);
      setChecks(error.checks || []);
    } finally {
      setBusy(false);
    }
  };

  const inv = discovery?.inventory || {};
  const server = inv.server || {};
  const settings = server.settings || {};
  const schemas = [...(inv.schemas || [])].sort((a, b) => (b.data_mb + b.index_mb) - (a.data_mb + a.index_mb));
  const tables = [...(inv.largest_tables || [])].sort((a, b) => (b.data_mb + b.index_mb) - (a.data_mb + a.index_mb));
  const noPk = inv.tables_without_primary_key || [];
  const accounts = Array.isArray(discovery?.accounts) ? discovery.accounts : null;
  const totalMb = schemas.reduce((sum, s) => sum + Number(s.data_mb || 0) + Number(s.index_mb || 0), 0);
  const totalTables = schemas.reduce((sum, s) => sum + Number(s.tables || 0), 0);

  return (
    <div style={{ display: "flex", flexDirection: "column", gap: "16px" }}>
      <section style={{ ...(styles?.panel || {}), padding: "12px", flexDirection: "row", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
        <label style={{ display: "flex", alignItems: "center", gap: "8px", fontSize: "11px", color: "#A4AAB3" }}>
          Database
          <select style={{ ...(styles?.formSelect || {}), width: "260px" }} value={selected}
            onChange={(e) => { setSelected(e.target.value); loadSaved(e.target.value); }}>
            {databases.length === 0 && <option value="">None yet: add one under Connect</option>}
            {databases.map((d) => <option key={d.name} value={d.name}>{dbOptionLabel(d)}</option>)}
          </select>
        </label>
        <button type="button" style={btnMain} disabled={busy || !selected} onClick={run}>{busy ? "Reading..." : "Run discovery"}</button>
        <span style={{ color: "#A4AAB3", fontSize: "11px" }}>
          {discovery ? `Last read ${inv.collected_at || ""} as ${inv.collected_as || ""}` : "Read-only: system catalogues only. Nothing is changed."}
        </span>
      </section>

      {(message || checks.length > 0) && (
        <section style={{ ...(styles?.panel || {}), padding: "10px 12px", fontFamily: "var(--font-mono, monospace)", fontSize: "11px", lineHeight: 1.9 }}>
          {checks.map((line, i) => (
            <div key={i}>
              <span style={{ color: line.status === "PASS" ? "#56D364" : line.status === "WARN" ? "#E3B341" : "#F28B82" }}>{line.status}</span>{"  "}{line.text}
            </div>
          ))}
          {message && <div style={{ color: notice ? "#C9CED5" : "#F28B82", fontFamily: "var(--font-sans)" }}>{message}</div>}
        </section>
      )}

      {discovery && (
        <>
          <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(150px, 1fr))", gap: "12px" }}>
            {[
              ["Version", server.version],
              ["Uptime", fmtUptime(server.uptime_s)],
              ["Data and indexes", fmtMb(totalMb)],
              ["Schemas", fmtInt(schemas.length)],
              ["Tables", fmtInt(totalTables)],
              ["Without primary key", fmtInt(noPk.length)],
            ].map(([label, value]) => (
              <div key={label} style={card}>
                <div style={{ fontSize: "11px", color: "#A4AAB3" }}>{label}</div>
                <div style={{ fontSize: "17px", fontWeight: 500, marginTop: "4px", color: label === "Without primary key" && noPk.length ? "#E3B341" : "#F3F6FA", wordBreak: "break-word" }}>{value}</div>
              </div>
            ))}
          </div>

          <Section styles={styles} title="Schemas" note="Application schemas (system schemas left out)">
            <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "11px" }}>
              <thead><tr><th style={head}>Schema</th><th style={{ ...head, textAlign: "right" }}>Tables</th><th style={{ ...head, textAlign: "right" }}>Rows (estimate)</th><th style={{ ...head, textAlign: "right" }}>Data</th><th style={{ ...head, textAlign: "right" }}>Indexes</th></tr></thead>
              <tbody>
                {schemas.map((s) => (
                  <tr key={s.schema}><td style={cell}>{s.schema}</td><td style={num}>{fmtInt(s.tables)}</td><td style={num}>{fmtInt(s.rows_est)}</td><td style={num}>{fmtMb(s.data_mb)}</td><td style={num}>{fmtMb(s.index_mb)}</td></tr>
                ))}
              </tbody>
            </table>
          </Section>

          <Section styles={styles} title="Largest tables" note={`Top ${tables.length} by size`}>
            <table style={{ width: "100%", minWidth: "760px", borderCollapse: "collapse", fontSize: "11px" }}>
              <thead><tr><th style={head}>Table</th><th style={head}>Engine</th><th style={{ ...head, textAlign: "right" }}>Rows (estimate)</th><th style={{ ...head, textAlign: "right" }}>Data</th><th style={{ ...head, textAlign: "right" }}>Indexes</th><th style={{ ...head, textAlign: "right" }}>Index count</th><th style={head}>Primary key</th></tr></thead>
              <tbody>
                {tables.map((t) => (
                  <tr key={`${t.schema}.${t.table}`}>
                    <td style={{ ...cell, fontFamily: "var(--font-mono, monospace)" }}>{t.schema}.{t.table}</td>
                    <td style={cell}>{t.engine}</td><td style={num}>{fmtInt(t.rows_est)}</td><td style={num}>{fmtMb(t.data_mb)}</td><td style={num}>{fmtMb(t.index_mb)}</td><td style={num}>{fmtInt(t.indexes)}</td>
                    <td style={{ ...cell, color: Number(t.primary_key) === 1 ? "#56D364" : "#E3B341" }}>{Number(t.primary_key) === 1 ? "Yes" : "No"}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </Section>

          {noPk.length > 0 && (
            <Section styles={styles} title="Tables without a primary key" note="Finding: slows replication and some queries; worth a key">
              <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "11px" }}>
                <thead><tr><th style={head}>Table</th><th style={{ ...head, textAlign: "right" }}>Rows (estimate)</th></tr></thead>
                <tbody>
                  {noPk.map((t) => <tr key={`${t.schema}.${t.table}`}><td style={{ ...cell, fontFamily: "var(--font-mono, monospace)" }}>{t.schema}.{t.table}</td><td style={num}>{fmtInt(t.rows_est)}</td></tr>)}
                </tbody>
              </table>
            </Section>
          )}

          <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(340px, 1fr))", gap: "16px" }}>
            <Section styles={styles} title="Settings">
              <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "11px" }}>
                <tbody>
                  {(inv.engine === "postgresql"
                    ? [["Database", inv.database || "-"], ["Connections now", fmtInt(server.threads_connected)], ["Read-only standby", server.in_recovery ? "yes" : "no"],
                       ...Object.entries(settings).sort(([a], [b]) => a.localeCompare(b)).map(([k, v]) => [k, String(v ?? "-")])]
                    : [
                    ["Buffer pool", `${fmtInt(settings.innodb_buffer_pool_size_mb)} MB`],
                    ["Max connections", fmtInt(settings.max_connections)],
                    ["Connections now", fmtInt(server.threads_connected)],
                    ["Character set", `${settings.character_set_server || "-"} / ${settings.collation_server || "-"}`],
                    ["performance_schema", onOff(settings.performance_schema)],
                    ["Slow query log", `${onOff(settings.slow_query_log)} (over ${settings.long_query_time ?? "-"} s)`],
                    ["Binary log", `${onOff(settings.log_bin)} (${settings.binlog_format || "-"})`],
                    ["innodb_flush_log_at_trx_commit", String(settings.innodb_flush_log_at_trx_commit ?? "-")],
                    ["Time zone", settings.time_zone || "-"],
                    ["SQL mode", settings.sql_mode || "-"],
                  ]).map(([k, v]) => (
                    <tr key={k}><td style={{ ...cell, color: "#A4AAB3", width: "45%" }}>{k}</td><td style={{ ...cell, wordBreak: "break-word" }}>{v}</td></tr>
                  ))}
                </tbody>
              </table>
            </Section>
            <Section styles={styles} title="Accounts" note="user@host only, never passwords">
              {accounts === null ? (
                <div style={{ padding: "12px", color: "#A4AAB3", fontSize: "11px", lineHeight: 1.6 }}>Not listed: the monitoring account cannot read mysql.user. This is optional.</div>
              ) : (
                <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "11px" }}>
                  <tbody>
                    {accounts.map((a) => (
                      <tr key={`${a.user}@${a.host}`}>
                        <td style={{ ...cell, fontFamily: "var(--font-mono, monospace)" }}>{a.user}@{a.host}</td>
                        <td style={{ ...cell, color: "#A4AAB3" }}>{a.user.startsWith("mysql.") || a.user === "debian-sys-maint" ? "system" : ""}{a.locked === "Y" ? " locked" : ""}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              )}
            </Section>
          </div>
        </>
      )}
    </div>
  );
}
