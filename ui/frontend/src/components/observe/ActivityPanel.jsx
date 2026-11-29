// dbplat-observe-activity: Customer Integration > Activity.
// What the customer's own application is doing, read from the statistics the
// database already keeps (performance_schema for MySQL). RunShore never
// generates load here and never resets the statistics (a reset is a write).
import CollapsibleSection from "../shared/CollapsibleSection"; // runshore-collapse-panels
import { useCallback, useEffect, useState } from "react";
import { getCustomerDatabaseActivity, listCustomerDatabases, readCustomerDatabaseActivity } from "./observeApi";
import { dbOptionLabel } from "./dbContext";

const btnMain = {
  height: "30px", padding: "0 12px", borderRadius: "4px", border: "1px solid #347D63", background: "#246B52",
  color: "#FFFFFF", fontSize: "11px", fontWeight: 500, cursor: "pointer", fontFamily: "var(--font-sans)",
};
const cell = { padding: "7px 12px", borderTop: "1px solid #313742", verticalAlign: "top" };
const head = { padding: "7px 12px", fontWeight: 500, color: "#A4AAB3", textAlign: "left" };
const num = { ...cell, textAlign: "right", fontVariantNumeric: "tabular-nums", whiteSpace: "nowrap" };
const card = { background: "#262B34", border: "1px solid #313742", borderRadius: "6px", padding: "10px 12px", minWidth: 0 };
const mono = { fontFamily: "var(--font-mono, monospace)", wordBreak: "break-word" };

const fmt = (v, digits = 0) => (v === null || v === undefined || Number.isNaN(Number(v)) ? "-" : Number(v).toLocaleString(undefined, { maximumFractionDigits: digits }));

// rates turns two status readings into per-second values.
function rates(before, after, interval) {
  if (!before || !after) return {};
  const up = Number(after.Uptime) - Number(before.Uptime);
  const secs = up > 0 ? up : Number(interval) || 5;
  const r = (k) => Math.max(0, (Number(after[k]) - Number(before[k])) / secs);
  return {
    qps: r("Questions"), selects: r("Com_select"),
    writes: r("Com_insert") + r("Com_update") + r("Com_delete"),
    commits: r("Com_commit") + r("Com_rollback"),
    lockWaits: Number(after.Innodb_row_lock_waits) - Number(before.Innodb_row_lock_waits),
    slow: Number(after.Slow_queries) - Number(before.Slow_queries),
  };
}

function Section({ styles, title, note, children }) {
  return (
    <CollapsibleSection id={`activity.${title}`} style={styles?.panel || {}}>
      <div style={styles?.panelHeader || {}}>
        <h3 style={styles?.panelTitle || {}}>{title}</h3>
        {note && <span style={{ color: "#A4AAB3", fontSize: "11px" }}>{note}</span>}
      </div>
      <div style={{ overflowX: "auto" }}>{children}</div>
    </CollapsibleSection>
  );
}

function QueryTable({ rows }) {
  if (!rows.length) {
    return <div style={{ padding: "12px", color: "#A4AAB3", fontSize: "11px" }}>No application statements recorded yet. Let the application run, then take another reading.</div>;
  }
  return (
    <table style={{ width: "100%", minWidth: "900px", borderCollapse: "collapse", fontSize: "11px" }}>
      <thead>
        <tr>
          <th style={head}>Statement (values shown as ?)</th><th style={head}>Schema</th>
          <th style={{ ...head, textAlign: "right" }}>Runs</th><th style={{ ...head, textAlign: "right" }}>Total</th>
          <th style={{ ...head, textAlign: "right" }}>Average</th><th style={{ ...head, textAlign: "right" }}>Rows read / sent</th>
          <th style={{ ...head, textAlign: "right" }}>Without index</th>
        </tr>
      </thead>
      <tbody>
        {rows.map((q, i) => {
          const ratio = Number(q.rows_sent) > 0 ? Number(q.rows_examined) / Number(q.rows_sent) : null;
          return (
            <tr key={i}>
              <td style={{ ...cell, ...mono, maxWidth: "460px" }}>{q.digest}</td>
              <td style={cell}>{q.schema || "-"}</td>
              <td style={num}>{fmt(q.count)}</td>
              <td style={num}>{fmt(q.total_s, 3)} s</td>
              <td style={num}>{fmt(q.avg_ms, 2)} ms</td>
              <td style={{ ...num, color: ratio !== null && ratio > 100 ? "#E3B341" : undefined }}>
                {fmt(q.rows_examined)} / {fmt(q.rows_sent)}{ratio !== null ? ` (${fmt(ratio, 0)}:1)` : ""}
              </td>
              <td style={{ ...num, color: Number(q.no_index_used) > 0 ? "#E3B341" : undefined }}>{fmt(q.no_index_used)}</td>
            </tr>
          );
        })}
      </tbody>
    </table>
  );
}

export default function ActivityPanel({ styles }) {
  const [databases, setDatabases] = useState([]);
  const [selected, setSelected] = useState("");
  const [reading, setReading] = useState(null);
  const [message, setMessage] = useState("");
  const [notice, setNotice] = useState(false); // a 409 answer is a notice ("not available yet"), not an error
  const [checks, setChecks] = useState([]);
  const [busy, setBusy] = useState(false);

  const loadSaved = useCallback(async (name) => {
    setReading(null);
    setChecks([]);
    setMessage(""); setNotice(false);
    if (!name) return;
    try {
      const data = await getCustomerDatabaseActivity(name);
      setReading(data.activity || null);
      setChecks(data.activity?.checks || []);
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
      const data = await readCustomerDatabaseActivity(selected);
      setReading(data.activity || null);
      setChecks(data.checks || []);
    } catch (error) {
      setMessage(error.message); setNotice(error.status === 409);
      setChecks(error.checks || []);
    } finally {
      setBusy(false);
    }
  };

  const a = reading?.activity || {};
  const r = rates(a.status_before, a.status_after, a.interval_s);
  const after = a.status_after || {};
  const byTime = a.top_by_time || [];
  const byCount = a.top_by_count || [];
  const waits = a.waits || [];
  const adminRows = a.admin_statements || [];
  const noIndex = byTime.concat(byCount).filter((q, i, all) => Number(q.no_index_used) > 0 && all.findIndex((x) => x.digest === q.digest) === i);

  return (
    <div className="runshore-activity-panel" style={{ display: "flex", flexDirection: "column", gap: "12px", minWidth: 0, minHeight: 0, height: "100%", overflow: "hidden" }}>
      <style>{`
        .runshore-activity-workspace { min-height: 0; }
        .runshore-activity-panel > .runshore-activity-scroll {
          flex: 1 1 auto; min-height: 0; overflow: auto;
          overscroll-behavior: contain; scrollbar-gutter: stable; padding-right: 3px;
        }
        .runshore-activity-panel > section:first-of-type { flex: 0 0 auto; position: relative; z-index: 1; }
        .runshore-activity-scroll > section { margin-bottom: 12px; }
        @media (max-width: 760px) {
          .runshore-activity-workspace { height: calc(100svh - 150px) !important; gap: 12px !important; }
          .runshore-activity-workspace > nav { flex-basis: 156px !important; width: 156px !important; min-width: 140px !important; }
        }
      `}</style>
      <section style={{ ...(styles?.panel || {}), padding: "12px", flexDirection: "row", alignItems: "center", gap: "10px", flexWrap: "wrap" }}>
        <label style={{ display: "flex", alignItems: "center", gap: "8px", fontSize: "11px", color: "#A4AAB3" }}>
          Database
          <select style={{ ...(styles?.formSelect || {}), width: "260px" }} value={selected}
            onChange={(e) => { setSelected(e.target.value); loadSaved(e.target.value); }}>
            {databases.length === 0 && <option value="">None yet: add one under Connect</option>}
            {databases.map((d) => <option key={d.name} value={d.name}>{dbOptionLabel(d)}</option>)}
          </select>
        </label>
        <button type="button" style={btnMain} disabled={busy || !selected} onClick={run}>{busy ? "Reading (about 10 s)..." : "Take a reading"}</button>
        <span style={{ color: "#A4AAB3", fontSize: "11px" }}>
          {reading ? `Last reading ${a.collected_at || ""}` : "Read-only: statistics the database already keeps. RunShore generates no load."}
        </span>
      </section>

      <div className="runshore-activity-scroll">
      {(message || checks.length > 0) && (
        <section style={{ ...(styles?.panel || {}), padding: "10px 12px", ...mono, fontSize: "11px", lineHeight: 1.9 }}>
          {checks.map((line, i) => (
            <div key={i}>
              <span style={{ color: line.status === "PASS" ? "#56D364" : line.status === "WARN" ? "#E3B341" : "#F28B82" }}>{line.status}</span>{"  "}{line.text}
            </div>
          ))}
          {message && <div style={{ color: notice ? "#C9CED5" : "#F28B82", fontFamily: "var(--font-sans)" }}>{message}</div>}
        </section>
      )}

      {reading && (
        <>
          <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(140px, 1fr))", gap: "12px" }}>
            {[
              ["Queries / s", fmt(r.qps, 1)],
              ["Reads / s", fmt(r.selects, 1)],
              ["Writes / s", fmt(r.writes, 1)],
              ["Explicit commits / s", fmt(r.commits, 1)],
              ["Connections", `${fmt(after.Threads_connected)} (peak ${fmt(after.Max_used_connections)})`],
              ["Running now", fmt(after.Threads_running)],
              ["Lock waits", `${fmt(r.lockWaits)} in 5 s, ${a.lock_waits_now ?? "-"} now`],
              ["Slow queries", `${fmt(r.slow)} in 5 s`],
            ].map(([label, value]) => (
              <div key={label} style={card}>
                <div style={{ fontSize: "11px", color: "#A4AAB3" }}>{label}</div>
                <div style={{ fontSize: "16px", fontWeight: 500, marginTop: "4px", color: "#F3F6FA" }}>{value}</div>
              </div>
            ))}
          </div>

          <div style={{ ...card, fontSize: "11px", color: "#C9CED5", lineHeight: 1.7 }}>
            Rates are from two readings 5 seconds apart. Statement totals below are counted since {a.statistics_since || "the database started"} ({a.engine === "postgresql" ? "pg_stat_statements; they start again when its statistics are reset" : "they start again when MySQL restarts"}; RunShore never resets them).
            {a.replica ? ` This database is a replica${a.replica_lag_s !== null && a.replica_lag_s !== undefined ? `, ${a.replica_lag_s} s behind its source` : ""}.` : " This database is not a replica."}
          </div>

          {noIndex.length > 0 && (
            <Section styles={styles} title="Statements running without an index" note="Finding: candidates for an index or a query change">
              <QueryTable rows={noIndex} />
            </Section>
          )}
          <Section styles={styles} title="Top statements by total time" note="Where the database spends its time">
            <QueryTable rows={byTime} />
          </Section>
          <Section styles={styles} title="Top statements by number of runs" note="What the application runs most">
            <QueryTable rows={byCount} />
          </Section>
          {adminRows.length > 0 && (
            <Section styles={styles} title="Administration and maintenance" note="Accounts, grants, flushes, backup locks, health checks: kept apart from the application's statements">
              <QueryTable rows={adminRows} />
            </Section>
          )}
          <Section styles={styles} title="Waits" note={a.engine === "postgresql" ? "Sessions waiting now, by wait event" : "Top wait events since MySQL started"}>
            <table style={{ width: "100%", borderCollapse: "collapse", fontSize: "11px" }}>
              <thead><tr><th style={head}>Event</th><th style={{ ...head, textAlign: "right" }}>Count</th><th style={{ ...head, textAlign: "right" }}>Total</th></tr></thead>
              <tbody>
                {waits.map((w) => <tr key={w.event}><td style={{ ...cell, ...mono }}>{w.event}</td><td style={num}>{fmt(w.count)}</td><td style={num}>{fmt(w.total_s, 3)} s</td></tr>)}
              </tbody>
            </table>
          </Section>
        </>
      )}
      </div>
    </div>
  );
}
