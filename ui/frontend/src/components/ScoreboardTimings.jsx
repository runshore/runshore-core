import React, { useState } from "react";

/*
 * ScoreboardTimings (dbplat-scoreboard-timings, dbplat-timings-v2) -- how long each test took,
 * under the assessment scoreboard. Same layout for every database and every scope.
 *
 * Data (ui/backend/routes/scoreboard_timings.go), per platform:
 *   timings_30d[scope][test]  the last 30 days (default view)      timings[scope][test]  all time
 *   { latest_s, latest_outcome, latest_ended, latest_untimed, latest_under_load, latest_not_started,
 *     typical_s, typical_under_load_s, best_s, runs, passed, failed, not_started, untimed, under_load }
 * from the results ledger (each test's own evidence files; nothing timed by hand).
 *
 * Honest counting: every run counts (timed or not); runs refused within 5 s are "did not start",
 * not failures; runs with a workload running are "under load" and compared only with each other.
 */

const TESTS = [
  ["PITR", "PITR restore"],
  ["FAILOVER", "Failover"],
  ["REPLICATION", "Replication"],
];
const DB_NAMES = { postgres: "PostgreSQL", mysql: "MySQL", mongodb: "MongoDB", sybase: "Sybase" };
const SCOPE_NAMES = { kubernetes: "Kubernetes", docker: "Docker", aws: "AWS", azure: "Azure", gcp: "GCP", vm: "VM" };
const WINDOWS = [["30d", "Last 30 days"], ["all", "All time"]];

const C = {
  border: "var(--border-low, #3F4550)",
  muted: "var(--color-text-muted, #A4AAB3)",
  dim: "var(--color-text-muted, #8B9096)",
  text: "var(--color-text-primary, #F3F3F3)",
  pass: "var(--status-idle, #32A879)",
  fail: "var(--status-critical, #D46A6A)",
  slow: "var(--status-warning, #D6A34D)",
  load: "var(--status-active, #6B9ACB)",
  on: "var(--panel-header-bg, #34393E)",
};

// One colour per database, the same in every chart (validated: colour-blind safe on the slate panel).
const DB_COLOR = { postgres: "#3987E5", mysql: "#D95926", mongodb: "#199E70", sybase: "#C98500" };

export function formatSeconds(value) {
  const s = Math.max(0, Math.round(Number(value) || 0));
  if (s < 60) return `${s}s`;
  if (s < 3600) return `${Math.floor(s / 60)}m ${String(s % 60).padStart(2, "0")}s`;
  return `${Math.floor(s / 3600)}h ${String(Math.floor((s % 3600) / 60)).padStart(2, "0")}m`;
}

const pick = (platform, win) => (win === "all" ? platform?.timings : platform?.timings_30d);
function cellFor(platform, win, scope, test) {
  const t = pick(platform, win)?.[scope]?.[test];
  return t && t.runs > 0 ? t : null;
}

function Toggle({ items, value, onPick }) {
  return (
    <div style={{ display: "inline-flex", border: `1px solid ${C.border}`, borderRadius: "4px", overflow: "hidden" }}>
      {items.map(([key, label], i) => (
        <button
          key={key}
          type="button"
          onClick={() => onPick(key)}
          style={{
            height: "26px", padding: "0 10px", border: 0, borderLeft: i ? `1px solid ${C.border}` : 0, margin: 0,
            background: key === value ? C.on : "transparent", color: key === value ? C.text : C.muted,
            fontFamily: "inherit", fontSize: "11px", letterSpacing: "0.05em", textTransform: "uppercase",
            fontWeight: key === value ? 600 : 400, cursor: "pointer",
          }}
        >
          {label}
        </button>
      ))}
    </div>
  );
}

function Cell({ t, isFastest }) {
  const pass = t.latest_outcome === "PASS";
  const ref = t.latest_under_load ? t.typical_under_load_s : t.typical_s;
  const slow = pass && !t.latest_untimed && ref > 0 && t.latest_s > ref * 1.5;
  const ran = t.passed + t.failed;
  const tip = [
    t.latest_ended ? `Latest run ended ${t.latest_ended.replace("T", " ").replace("Z", " UTC")}` : "",
    t.latest_under_load ? "A workload was running during the latest run." : "",
    t.untimed ? `${t.untimed} run(s) have no recorded start time: counted, not timed.` : "",
    t.not_started ? `${t.not_started} run(s) were refused within 5 seconds (e.g. database not deployed) - shown apart from failures.` : "",
  ].filter(Boolean).join("\n");
  const big = t.latest_untimed ? (pass ? "PASS" : "FAIL") : `${formatSeconds(t.latest_s)}${pass ? "" : t.latest_not_started ? " NOT STARTED" : " FAIL"}`;
  return (
    <div
      title={tip || undefined}
      style={{ display: "inline-block", minWidth: "104px", padding: "4px 6px", borderRadius: "6px", border: `1px solid ${isFastest ? C.pass : "transparent"}` }}
    >
      <div style={{ fontSize: "13px", fontWeight: "bold", color: pass ? (slow ? C.slow : C.pass) : t.latest_not_started ? C.muted : C.fail }}>
        {big}
      </div>
      {t.latest_untimed && <div style={{ fontSize: "10px", color: C.dim }}>no time recorded</div>}
      {t.latest_under_load && (
        <div style={{ fontSize: "10px", color: C.load, whiteSpace: "nowrap" }}>under load</div>
      )}
      <div style={{ fontSize: "10px", color: C.muted, marginTop: "2px", whiteSpace: "nowrap" }}>
        {t.typical_s > 0 ? `typical ${formatSeconds(t.typical_s)}` : t.typical_under_load_s > 0 ? "" : "no timed pass yet"}
      </div>
      {t.typical_under_load_s > 0 && (
        <div style={{ fontSize: "10px", color: C.load, whiteSpace: "nowrap" }}>under load {formatSeconds(t.typical_under_load_s)}</div>
      )}
      {t.best_s > 0 && <div style={{ fontSize: "10px", color: C.muted, whiteSpace: "nowrap" }}>best {formatSeconds(t.best_s)}</div>}
      <div style={{ fontSize: "10px", color: t.failed ? C.text : C.dim, marginTop: "2px", whiteSpace: "nowrap" }}>
        {t.passed}/{ran} passed
      </div>
      {t.not_started > 0 && (
        <div style={{ fontSize: "10px", color: C.dim, whiteSpace: "nowrap" }}>{t.not_started} did not start</div>
      )}
      {(slow || isFastest) && (
        <div style={{ fontSize: "10px", color: slow ? C.slow : C.pass, whiteSpace: "nowrap" }}>
          {slow ? "slower than usual" : "fastest"}
        </div>
      )}
    </div>
  );
}


// ---- charts above the table (dbplat-timings-charts): the picture first, the table to drill into
function Panel({ title, sub, children, right }) {
  return (
    <div style={{ border: `1px solid ${C.border}`, borderRadius: "4px", padding: "10px 12px", minWidth: 0 }}>
      <div style={{ display: "flex", justifyContent: "space-between", alignItems: "baseline", gap: "8px", marginBottom: "8px" }}>
        <div>
          <div style={{ color: C.text, fontSize: "11px", fontWeight: 600, letterSpacing: "0.05em", textTransform: "uppercase" }}>{title}</div>
          {sub && <div style={{ color: C.dim, fontSize: "10px", marginTop: "2px" }}>{sub}</div>}
        </div>
        {right}
      </div>
      {children}
    </div>
  );
}

function Legend({ dbs, focus, onFocus }) {
  return (
    <div style={{ display: "flex", gap: "12px", flexWrap: "wrap", alignItems: "center", marginTop: "6px" }}>
      {dbs.map((db) => (
        <button key={db} type="button" onClick={() => onFocus(db)} style={{ background: "none", border: 0, padding: 0, cursor: "pointer", display: "inline-flex", alignItems: "center", gap: "5px", color: C.text, fontSize: "10px", fontFamily: "inherit", opacity: focus && focus !== db ? 0.45 : 1 }}>
          <span style={{ width: "10px", height: "10px", background: DB_COLOR[db] || C.dim, borderRadius: "2px" }} />{DB_NAMES[db] || db}
        </button>
      ))}
    </div>
  );
}

function PassRate({ rows, focus, onFocus }) {
  return (
    <Panel title="Pass rate" sub="every test that ran, this scope">
      {rows.map((r) => {
        const pct = r.ran ? (100 * r.passed) / r.ran : 0;
        return (
          <button key={r.db} type="button" onClick={() => onFocus(r.db)}
            title={`${r.name}: ${r.passed} of ${r.ran} runs passed${r.notStarted ? `, ${r.notStarted} did not start` : ""}${r.load ? `, ${r.load} under load` : ""}`}
            style={{ display: "grid", gridTemplateColumns: "84px 1fr 92px", alignItems: "center", gap: "8px", width: "100%", background: "none", border: 0, padding: "3px 0", cursor: "pointer", opacity: focus && focus !== r.db ? 0.45 : 1, fontFamily: "inherit" }}>
            <span style={{ color: C.text, fontSize: "11px", textAlign: "left" }}>{r.name}</span>
            <span style={{ height: "12px", background: "rgba(255,255,255,0.06)", borderRadius: "0 4px 4px 0", overflow: "hidden" }}>
              <span style={{ display: "block", height: "100%", width: `${pct}%`, background: DB_COLOR[r.db], borderRadius: "0 4px 4px 0" }} />
            </span>
            <span style={{ color: C.text, fontSize: "11px", textAlign: "right", whiteSpace: "nowrap" }}>
              {r.ran ? `${Math.round(pct)}%` : "—"} <span style={{ color: C.dim }}>{r.ran ? `${r.passed}/${r.ran}` : ""}</span>
            </span>
          </button>
        );
      })}
    </Panel>
  );
}

function TypicalTimes({ tests, platforms, cell, focus, onFocus }) {
  return (
    <Panel title="Typical time" sub="median passed run without a workload; each test on its own scale">
      <div style={{ display: "grid", gridTemplateColumns: `repeat(${tests.length}, minmax(0, 1fr))`, gap: "12px" }}>
        {tests.map(([test, label]) => {
          const vals = platforms.map((p) => ({ db: p.platform, t: cell(p, test) })).filter((x) => x.t && x.t.typical_s > 0);
          const top = Math.max(1, ...vals.map((x) => x.t.typical_s));
          return (
            <div key={test} style={{ minWidth: 0 }}>
              <div style={{ color: C.muted, fontSize: "10px", marginBottom: "4px" }}>{label}</div>
              <div style={{ display: "flex", alignItems: "flex-end", gap: "4px", height: "76px", borderBottom: `1px solid ${C.border}` }}>
                {platforms.map((p) => {
                  const x = vals.find((v) => v.db === p.platform);
                  return (
                    <button key={p.platform} type="button" onClick={() => onFocus(p.platform)}
                      title={x ? `${DB_NAMES[p.platform] || p.platform} ${label}: typical ${formatSeconds(x.t.typical_s)}${x.t.typical_under_load_s ? `, under load ${formatSeconds(x.t.typical_under_load_s)}` : ""}` : `${DB_NAMES[p.platform] || p.platform}: no ${label.toLowerCase()} test`}
                      style={{ flex: 1, height: "100%", display: "flex", flexDirection: "column", justifyContent: "flex-end", alignItems: "center", background: "none", border: 0, padding: 0, cursor: "pointer", opacity: focus && focus !== p.platform ? 0.45 : 1, minWidth: 0 }}>
                      {x ? (
                        <>
                          <span style={{ color: C.text, fontSize: "9px", whiteSpace: "nowrap", marginBottom: "2px" }}>{formatSeconds(x.t.typical_s)}</span>
                          <span style={{ width: "100%", maxWidth: "22px", height: `${Math.max(3, (58 * x.t.typical_s) / top)}px`, background: DB_COLOR[p.platform], borderRadius: "4px 4px 0 0" }} />
                        </>
                      ) : <span style={{ color: C.dim, fontSize: "10px" }}>—</span>}
                    </button>
                  );
                })}
              </div>
            </div>
          );
        })}
      </div>
      <Legend dbs={platforms.map((p) => p.platform)} focus={focus} onFocus={onFocus} />
    </Panel>
  );
}

function Trend({ tests, platforms, cell, focus, onFocus }) {
  const [test, setTest] = useState("FAILOVER");
  const [hover, setHover] = useState(null);
  const series = platforms.map((p) => ({ db: p.platform, pts: (cell(p, test)?.recent || []) })).filter((x) => x.pts.length);
  const all = series.flatMap((x) => x.pts);
  const W = 380, H = 150, L = 44, R = 8, T = 8, B = 18;
  const t0 = all.length ? Math.min(...all.map((p) => p.t)) : 0, t1 = all.length ? Math.max(...all.map((p) => p.t)) : 1;
  const sorted = all.map((p) => p.s).sort((a, b) => a - b);
  const top = Math.max(1, sorted.length ? sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * 0.95))] * 1.15 : 1);   // a 60-minute hang does not flatten the rest
  const x = (t) => L + ((t - t0) / Math.max(1, t1 - t0)) * (W - L - R);
  const y = (s) => T + (1 - Math.min(s, top) / top) * (H - T - B);
  const day = (t) => new Date(t * 1000).toISOString().slice(5, 10);
  const pick = (
    <Toggle items={tests.map(([k, l]) => [k, l.replace(" restore", "")])} value={test} onPick={(k) => { setTest(k); setHover(null); }} />
  );
  return (
    <Panel title="Trend" sub="every timed run (last 40 per database): × failed · ○ under load">
      <div style={{ marginBottom: "6px" }}>{pick}</div>
      {series.length === 0 ? <div style={{ color: C.dim, fontSize: "11px", padding: "30px 0", textAlign: "center" }}>No timed runs of this test on this scope.</div> : (
        <>
          <svg viewBox={`0 0 ${W} ${H}`} width="100%" role="img" aria-label={`Run times over time, ${test}`} onMouseLeave={() => setHover(null)} style={{ display: "block" }}>
            {[0, 0.5, 1].map((f) => (
              <g key={f}>
                <line x1={L} x2={W - R} y1={y(f * top)} y2={y(f * top)} stroke={C.border} strokeWidth="0.6" />
                <text x={L - 5} y={y(f * top) + 3} fill={C.dim} fontSize="10" textAnchor="end">{formatSeconds(f * top)}</text>
              </g>
            ))}
            <text x={L} y={H - 3} fill={C.dim} fontSize="10">{day(t0)}</text>
            <text x={W - R} y={H - 3} fill={C.dim} fontSize="10" textAnchor="end">{day(t1)}</text>
            {series.map(({ db, pts }) => {
              const dim = focus && focus !== db ? 0.2 : 1;
              const ok = pts.filter((p) => !p.n);
              return (
                <g key={db} opacity={dim}>
                  <path d={ok.map((p, i) => `${i ? "L" : "M"}${x(p.t).toFixed(1)},${y(p.s).toFixed(1)}`).join(" ")} fill="none" stroke={DB_COLOR[db]} strokeWidth="2" strokeLinejoin="round" />
                  {pts.map((p, i) => p.o !== "PASS"
                    ? <text key={i} x={x(p.t)} y={y(p.s) + 3.5} fill={C.text} fontSize="11" textAnchor="middle">×</text>
                    : <circle key={i} cx={x(p.t)} cy={y(p.s)} r={p.l ? 4.5 : 2.5} fill={p.l ? "var(--panel-bg, #2D3135)" : DB_COLOR[db]} stroke={DB_COLOR[db]} strokeWidth={p.l ? 2 : 0} />)}
                  {pts.map((p, i) => (
                    <circle key={`h${i}`} cx={x(p.t)} cy={y(p.s)} r="9" fill="transparent" style={{ cursor: "pointer" }}
                      onMouseEnter={() => setHover({ db, p })} onClick={() => onFocus(db)} />
                  ))}
                </g>
              );
            })}
          </svg>
          <div style={{ display: "flex", gap: "12px", flexWrap: "wrap", alignItems: "center", marginTop: "4px", minHeight: "16px" }}>
            {series.map(({ db }) => (
              <button key={db} type="button" onClick={() => onFocus(db)} style={{ background: "none", border: 0, padding: 0, cursor: "pointer", display: "inline-flex", alignItems: "center", gap: "5px", color: C.text, fontSize: "10px", fontFamily: "inherit", opacity: focus && focus !== db ? 0.45 : 1 }}>
                <span style={{ width: "10px", height: "3px", background: DB_COLOR[db], borderRadius: "2px" }} />{DB_NAMES[db] || db}
              </button>
            ))}
            <span style={{ marginLeft: "auto", color: C.text, fontSize: "10px" }}>
              {hover ? `${DB_NAMES[hover.db] || hover.db} · ${new Date(hover.p.t * 1000).toISOString().slice(0, 16).replace("T", " ")} UTC · ${formatSeconds(hover.p.s)} · ${hover.p.n ? "did not start" : hover.p.o}${hover.p.l ? " · under load" : ""}` : ""}
            </span>
          </div>
        </>
      )}
    </Panel>
  );
}

export default function ScoreboardTimings({ scoreboard, scopes }) {
  const [picked, setPicked] = useState(null);
  const [win, setWin] = useState("30d");
  const [focus, setFocus] = useState(null);   // a database clicked in a chart: its column is highlighted below
  const onFocus = (db) => setFocus((f) => (f === db ? null : db));
  const platforms = Array.isArray(scoreboard) ? scoreboard : [];
  const scopeList = Array.isArray(scopes) && scopes.length ? scopes : Object.keys(SCOPE_NAMES);
  const anyData = (w) => scopeList.filter((sc) => platforms.some((p) => pick(p, w)?.[sc]));
  const withData = anyData(win).length ? anyData(win) : anyData("all");

  if (anyData("all").length === 0) {
    return (
      <div style={{ color: C.muted, padding: "12px 0", fontSize: "11px" }}>
        TIMINGS: no test runs yet. They appear after the first PITR, failover or replication run.
      </div>
    );
  }

  const scope = withData.includes(picked) ? picked : withData.includes("kubernetes") ? "kubernetes" : withData[0];
  const th = { padding: "8px 6px", borderBottom: `1px solid ${C.border}`, fontSize: "11px", textAlign: "center", color: C.muted, fontWeight: "bold" };
  const td = { padding: "6px", borderBottom: `1px solid ${C.border}`, textAlign: "center", verticalAlign: "top" };
  const totals = platforms.reduce((a, p) => {
    for (const [test] of TESTS) {
      const t = cellFor(p, win, scope, test);
      if (t) { a.passed += t.passed; a.ran += t.passed + t.failed; a.load += t.under_load || 0; }
    }
    return a;
  }, { passed: 0, ran: 0, load: 0 });

  return (
    <div style={{ marginTop: "16px" }}>
      <div style={{ display: "flex", justifyContent: "space-between", alignItems: "flex-end", marginBottom: "8px", gap: "8px", flexWrap: "wrap" }}>
        <div>
          <div style={{ color: C.text, fontWeight: "bold" }}>TIMINGS</div>
          <div style={{ color: C.muted, fontSize: "10px", marginTop: "3px" }}>
            How long each test took, by database, one scope at a time.{" "}
            {totals.ran > 0 && (
              <span style={{ color: C.text }}>
                {WINDOWS.find(([k]) => k === win)[1]}: {totals.passed}/{totals.ran} passed
                {totals.ran ? ` (${Math.round((100 * totals.passed) / totals.ran)}%)` : ""}
                {totals.load ? `, ${totals.load} under load` : ""}.
              </span>
            )}
          </div>
        </div>
        <div style={{ display: "flex", gap: "8px", flexWrap: "wrap", alignItems: "center" }}>
          <Toggle items={WINDOWS} value={win} onPick={setWin} />
          <Toggle items={withData.map((sc) => [sc, SCOPE_NAMES[sc] || sc])} value={scope} onPick={setPicked} />
        </div>
      </div>

      <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(300px, 1fr))", gap: "10px", marginBottom: "10px" }}>
        <PassRate
          focus={focus}
          onFocus={onFocus}
          rows={platforms.map((p) => {
            const r = { db: p.platform, name: DB_NAMES[p.platform] || p.platform, passed: 0, ran: 0, notStarted: 0, load: 0 };
            for (const [test] of TESTS) {
              const t = cellFor(p, win, scope, test);
              if (t) { r.passed += t.passed; r.ran += t.passed + t.failed; r.notStarted += t.not_started; r.load += t.under_load || 0; }
            }
            return r;
          })}
        />
        <TypicalTimes tests={TESTS} platforms={platforms} cell={(p, test) => cellFor(p, win, scope, test)} focus={focus} onFocus={onFocus} />
        <Trend tests={TESTS} platforms={platforms} cell={(p, test) => cellFor(p, win, scope, test)} focus={focus} onFocus={onFocus} />
      </div>
      {focus && (
        <div style={{ color: C.muted, fontSize: "10px", marginBottom: "6px" }}>
          Showing {DB_NAMES[focus] || focus} highlighted below.{" "}
          <button type="button" onClick={() => setFocus(null)} style={{ background: "none", border: 0, color: C.load, cursor: "pointer", fontSize: "10px", padding: 0, fontFamily: "inherit" }}>Clear</button>
        </div>
      )}

      <div style={{ border: `1px solid ${C.border}`, borderRadius: "4px", overflowX: "auto" }}>
        <table style={{ width: "100%", borderCollapse: "collapse" }}>
          <thead>
            <tr>
              <th style={{ ...th, textAlign: "left" }}>TEST</th>
              {platforms.map((p) => (
                <th key={p.platform} style={{ ...th, color: focus === p.platform ? C.text : th.color, borderBottom: `2px solid ${focus === p.platform ? DB_COLOR[p.platform] : "transparent"}`, cursor: "pointer" }} onClick={() => onFocus(p.platform)}>
                  <span style={{ display: "inline-block", width: "8px", height: "8px", borderRadius: "2px", background: DB_COLOR[p.platform] || C.dim, marginRight: "6px" }} />
                  {(DB_NAMES[p.platform] || p.platform).toUpperCase()}
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {TESTS.map(([test, label]) => {
              const typicals = platforms.map((p) => cellFor(p, win, scope, test)).filter((t) => t && t.typical_s > 0).map((t) => t.typical_s);
              const fastest = typicals.length > 1 ? Math.min(...typicals) : null;
              return (
                <tr key={test}>
                  <td style={{ ...td, textAlign: "left", color: C.text, fontSize: "11px", verticalAlign: "middle" }}>{label}</td>
                  {platforms.map((p) => {
                    const t = cellFor(p, win, scope, test);
                    const everRun = cellFor(p, "all", scope, test);
                    if (!t) {
                      return (
                        <td key={p.platform} style={{ ...td, color: C.dim, verticalAlign: "middle" }}
                            title={everRun ? "No runs in this window (see All time)" : "This test does not run for this database on this scope"}>
                          {everRun ? <span style={{ fontSize: "10px" }}>none in 30 days</span> : "—"}
                        </td>
                      );
                    }
                    return (
                      <td key={p.platform} style={{ ...td, background: focus === p.platform ? "rgba(255,255,255,0.04)" : undefined, opacity: focus && focus !== p.platform ? 0.55 : 1 }}>
                        <Cell t={t} isFastest={fastest != null && t.typical_s === fastest} />
                      </td>
                    );
                  })}
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
      <div style={{ color: C.dim, fontSize: "10px", marginTop: "6px", lineHeight: 1.5 }}>
        Big number = latest run (green PASS, red FAIL, amber = over 50% slower than its usual time). Typical = median of passed runs
        without a workload; <span style={{ color: C.load }}>under load</span> = runs with a workload running, compared only with each other.
        Passed counts every run that ran; runs refused within 5 seconds are shown as "did not start". Times come from each test's own
        evidence files (results ledger); runs without a recorded start are counted but not timed.
      </div>
    </div>
  );
}
