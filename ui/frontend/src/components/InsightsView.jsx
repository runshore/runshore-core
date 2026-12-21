import React, { useMemo, useState } from "react";

/*
 * InsightsView (dbplat-insights-charts) -- Insights > Report output in ACTIVITY, with charts:
 *   throughput over the run (tests and outages marked), latency over the run, and each
 *   monitoring tool's average next to the workload's own. The data is the report's
 *   "INSIGHTS_CHART {...}" line; the report text is shown underneath without it.
 */

const C = {
  text: "var(--color-text-primary, #F3F3F3)",
  muted: "var(--color-text-muted, #BDBDBD)",
  border: "var(--border-low, #5B5B5B)",
  panel: "var(--input-bg, #3F3F3F)",
  line: "#6B9ACB",
  latency: "#9FB7D1",
  test: "#D6A34D",
  outage: "#D46A6A",
  pass: "#7FB77E",
};
const MARK = "INSIGHTS_CHART ";

function splitInsights(text) {
  const lines = String(text || "").split("\n");
  let data = null;
  const rest = [];
  for (const line of lines) {
    if (line.startsWith(MARK)) {
      try { data = JSON.parse(line.slice(MARK.length)); } catch { /* keep the text only */ }
    } else rest.push(line);
  }
  return { data, text: rest.join("\n") };
}

const hhmmss = (t) => new Date(t * 1000).toISOString().slice(11, 19);
const fmt = (v, nd = 0) => (v == null ? "-" : Number(v).toLocaleString(undefined, { maximumFractionDigits: nd }));

function niceMax(v) {
  if (!(v > 0)) return 1;
  const p = Math.pow(10, Math.floor(Math.log10(v)));
  return [1, 2, 2.5, 5, 10].map((m) => m * p).find((m) => m >= v);
}

function TimeChart({ title, points, index, unit, color, tests = [], outages = [], height = 170, nd = 0 }) {
  const [hover, setHover] = useState(null);
  const pts = points.filter((p) => p[index] != null);
  if (pts.length < 2) return null;
  const W = 720, H = height, L = 52, R = 12, T = 12, B = 24;
  const t0 = points[0][0], t1 = points[points.length - 1][0], span = Math.max(1, t1 - t0);
  const top = niceMax(Math.max(...pts.map((p) => p[index])));
  const x = (t) => L + ((t - t0) / span) * (W - L - R);
  const y = (v) => T + (1 - v / top) * (H - T - B);
  const segs = [];
  let gap = true;   // a missing value (workload stopped) breaks the line
  for (const p of points) {
    if (p[index] == null) { gap = true; segs.push(""); continue; }
    segs.push(`${gap ? "M" : "L"}${x(p[0]).toFixed(1)},${y(p[index]).toFixed(1)}`);
    gap = false;
  }
  const path = segs.join(" ");
  const ticks = [0, 0.5, 1].map((f) => f * top);
  const onMove = (e) => {
    const r = e.currentTarget.getBoundingClientRect();
    const t = t0 + ((((e.clientX - r.left) / r.width) * W - L) / (W - L - R)) * span;
    let best = pts[0];
    for (const p of pts) if (Math.abs(p[0] - t) < Math.abs(best[0] - t)) best = p;
    setHover(best);
  };
  return (
    <figure style={{ margin: 0 }}>
      <figcaption style={{ color: C.muted, fontSize: "10px", marginBottom: "4px" }}>
        {title} <span style={{ opacity: 0.8 }}>({unit})</span>
        {hover && <span style={{ color: C.text, marginLeft: "10px" }}>{hhmmss(hover[0])} · {fmt(hover[index], nd)}</span>}
      </figcaption>
      <svg viewBox={`0 0 ${W} ${H}`} width="100%" role="img" aria-label={title}
           onMouseMove={onMove} onMouseLeave={() => setHover(null)} style={{ display: "block", background: C.panel, borderRadius: "4px" }}>
        {outages.map(([a, b], i) => (
          <rect key={`o${i}`} x={x(a)} y={T} width={Math.max(2, x(b) - x(a))} height={H - T - B} fill={C.outage} opacity="0.18" />
        ))}
        {tests.map((t, i) => (
          <g key={`t${i}`}>
            <rect x={x(Math.max(t0, t.start))} y={T} width={Math.max(2, x(Math.min(t1, t.end)) - x(Math.max(t0, t.start)))} height={H - T - B} fill={C.test} opacity="0.16" />
            <line x1={x(Math.max(t0, t.start))} x2={x(Math.max(t0, t.start))} y1={T} y2={H - B} stroke={C.test} strokeDasharray="3 3" />
            <text x={x(Math.max(t0, t.start)) + 4} y={T + 11 + (i % 2) * 12} fill={C.test} fontSize="10">{t.test}</text>
          </g>
        ))}
        {ticks.map((v) => (
          <g key={v}>
            <line x1={L} x2={W - R} y1={y(v)} y2={y(v)} stroke={C.border} strokeWidth="0.5" />
            <text x={L - 6} y={y(v) + 3} fill={C.muted} fontSize="10" textAnchor="end">{fmt(v, nd)}</text>
          </g>
        ))}
        <path d={path} fill="none" stroke={color} strokeWidth="1.8" strokeLinejoin="round" />
        {hover && <circle cx={x(hover[0])} cy={y(hover[index])} r="3.5" fill={color} />}
        {hover && <line x1={x(hover[0])} x2={x(hover[0])} y1={T} y2={H - B} stroke={C.muted} strokeWidth="0.5" />}
        <text x={L} y={H - 6} fill={C.muted} fontSize="10">{hhmmss(t0)}</text>
        <text x={W - R} y={H - 6} fill={C.muted} fontSize="10" textAnchor="end">{hhmmss(t1)}</text>
      </svg>
    </figure>
  );
}

function ToolBars({ tools }) {
  if (!tools?.length) return null;
  const top = niceMax(Math.max(1, ...tools.map((b) => b.ops || 0)));
  return (
    <figure style={{ margin: 0 }}>
      <figcaption style={{ color: C.muted, fontSize: "10px", marginBottom: "6px" }}>Average ops/s · the workload and each monitoring tool (same window)</figcaption>
      <div style={{ display: "grid", gridTemplateColumns: "88px 1fr 70px", gap: "6px 10px", alignItems: "center", fontSize: "11px" }}>
        {tools.map((b) => (
          <React.Fragment key={b.label}>
            <span style={{ color: C.text }}>{b.label}</span>
            <div title={b.note} style={{ background: C.panel, borderRadius: "3px", height: "14px", overflow: "hidden" }}>
              {b.ops != null
                ? <div style={{ width: `${(100 * b.ops) / top}%`, height: "100%", background: b.label === "Workload" ? C.line : C.latency }} />
                : <div style={{ color: C.muted, fontSize: "10px", lineHeight: "14px", paddingLeft: "6px", whiteSpace: "nowrap" }}>{b.note}</div>}
            </div>
            <span style={{ color: b.ops != null ? C.text : C.muted, textAlign: "right" }}>{b.ops != null ? fmt(b.ops, 1) : "no data"}</span>
          </React.Fragment>
        ))}
      </div>
    </figure>
  );
}

function TestTable({ tests }) {
  if (!tests?.length) return null;
  const cell = { padding: "4px 8px", borderBottom: `1px solid ${C.border}`, textAlign: "left" };
  return (
    <table style={{ borderCollapse: "collapse", fontSize: "11px", color: C.text }}>
      <thead><tr style={{ color: C.muted }}>
        <th style={cell}>Test</th><th style={cell}>Started</th><th style={cell}>Result</th>
        <th style={cell}>Normal</th><th style={cell}>Lowest</th><th style={cell}>Below normal for</th>
      </tr></thead>
      <tbody>{tests.map((t, i) => (
        <tr key={i}>
          <td style={{ ...cell, color: C.test }}>{t.test}</td>
          <td style={cell}>{hhmmss(t.start)}</td>
          <td style={{ ...cell, color: t.outcome === "PASS" ? C.pass : C.outage }}>{t.outcome}</td>
          <td style={cell}>{fmt(t.baseline)}</td>
          <td style={cell}>{t.low == null ? "-" : `${fmt(t.low)}${t.baseline ? ` (${fmt((100 * t.low) / t.baseline)}%)` : ""}`}</td>
          <td style={cell}>{t.below_s == null ? "-" : `${Math.round(t.below_s)} s`}</td>
        </tr>
      ))}</tbody>
    </table>
  );
}

export default function InsightsView({ entry }) {
  const { data, text } = useMemo(() => splitInsights(entry?.logStream), [entry?.logStream]);
  const textView = <div style={{ whiteSpace: "pre-wrap" }}>{text}</div>;
  if (!data || !data.points?.length) return textView;
  const hasLatency = data.points.some((p) => p[2] != null);
  return (
    <div style={{ display: "flex", flexDirection: "column", gap: "14px" }}>
      <div style={{ display: "flex", flexDirection: "column", gap: "14px", paddingBottom: "12px", borderBottom: `1px solid ${C.border}` }}>
        <div style={{ color: C.text, fontSize: "12px", fontWeight: 500 }}>
          {data.database} · workload {hhmmss(data.points[0][0])} to {hhmmss(data.points[data.points.length - 1][0])}
          <span style={{ color: C.muted, fontWeight: 400, marginLeft: "10px", fontSize: "10px" }}>
            <span style={{ color: C.test }}>■</span> test&nbsp;&nbsp;<span style={{ color: C.outage }}>■</span> workload stopped
          </span>
        </div>
        <TimeChart title="Throughput" points={data.points} index={1} unit={data.unit} color={C.line} tests={data.tests} outages={data.outages} />
        {hasLatency && <TimeChart title="Latency" points={data.points} index={2} unit="ms" color={C.latency} tests={data.tests} outages={data.outages} height={120} nd={1} />}
        <TestTable tests={data.tests} />
        <ToolBars tools={data.tools} />
      </div>
      {textView}
    </div>
  );
}
