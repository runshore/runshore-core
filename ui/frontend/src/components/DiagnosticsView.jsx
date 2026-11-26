import React, { useEffect, useMemo, useRef, useState } from "react";

/*
 * DiagnosticsView (dbplat-diagnostics-find) -- Run Diagnostics output in ACTIVITY, with the
 * search built in (no separate FIND window) and one-click jumps to each kubectl section.
 * Sections come from the gateway's "===== <pod or namespace> | <LABEL> =====" headers.
 */

const CHIPS = [
  ["PODS", "Pods"],
  ["TOP PODS", "Top pods"],
  ["EVENTS", "Events"],
  ["SERVICES AND STORAGE", "Services & storage"],
  ["TOP NODES", "Top nodes"],
  ["POD DESCRIPTION", "Describe"],
  ["CURRENT LOGS", "Logs"],
  ["PREVIOUS CONTAINER LOGS", "Previous logs"],
  ["POD YAML", "YAML"],
];
const HEADER = /^===== (.+?) \| (.+?) =====$/;

export function parseDiagnostics(text) {
  const lines = String(text || "").split("\n");
  const sections = [];
  lines.forEach((line, i) => {
    const m = line.match(HEADER);
    if (m) sections.push({ line: i, target: m[1], label: m[2] });
  });
  return { lines, sections };
}

export function findMatches(lines, query) {
  const q = query.trim().toLowerCase();
  if (!q) return [];
  const out = [];
  lines.forEach((line, i) => {
    const low = line.toLowerCase();
    let at = low.indexOf(q);
    while (at !== -1) {
      out.push({ line: i, start: at, end: at + q.length });
      at = low.indexOf(q, at + q.length);
    }
  });
  return out;
}

const C = {
  text: "var(--color-text-primary, #F3F3F3)",
  muted: "var(--color-text-muted, #BDBDBD)",
  border: "var(--border-low, #5B5B5B)",
  input: "var(--input-bg, #3F3F3F)",
  mark: "#D6A34D",
  current: "#F59E0B",
  header: "#6B9ACB",
  fail: "#D46A6A",
};

export default function DiagnosticsView({ entry }) {
  const text = entry?.logStream || "";
  const { lines, sections } = useMemo(() => parseDiagnostics(text), [text]);
  const [query, setQuery] = useState("");
  const [current, setCurrent] = useState(0);
  const [chipCursor, setChipCursor] = useState({});
  const matches = useMemo(() => findMatches(lines, query), [lines, query]);
  const lineRefs = useRef({});

  useEffect(() => setCurrent(0), [query]);
  useEffect(() => {
    const m = matches[current];
    if (m && lineRefs.current[m.line]) lineRefs.current[m.line].scrollIntoView({ block: "center" });
  }, [matches, current]);

  const step = (d) => matches.length && setCurrent((c) => (c + d + matches.length) % matches.length);
  const jump = (label) => {
    const hits = sections.filter((s) => s.label === label);
    if (!hits.length) return;
    const next = ((chipCursor[label] ?? -1) + 1) % hits.length;
    setChipCursor({ ...chipCursor, [label]: next });
    const el = lineRefs.current[hits[next].line];
    if (el) el.scrollIntoView({ block: "start" });
  };
  const present = CHIPS.filter(([label]) => sections.some((s) => s.label === label));
  const byLine = {};
  matches.forEach((m, i) => (byLine[m.line] = byLine[m.line] || []).push({ ...m, i }));

  const renderLine = (line, i) => {
    const hits = byLine[i];
    const isHeader = HEADER.test(line);
    const style = isHeader
      ? { color: C.header, fontWeight: 600, marginTop: "10px" }
      : line.startsWith("$ ") ? { color: C.muted }
      : line.startsWith("[COMMAND FAILED]") ? { color: C.fail } : null;
    let body = line || " ";
    if (hits) {
      const parts = []; let at = 0;
      hits.forEach((h) => {
        parts.push(line.slice(at, h.start));
        parts.push(
          <mark key={h.i} style={{ background: h.i === current ? C.current : C.mark, color: "#111", borderRadius: "2px" }}>
            {line.slice(h.start, h.end)}
          </mark>
        );
        at = h.end;
      });
      parts.push(line.slice(at));
      body = parts;
    }
    return (
      <div key={i} ref={(el) => (lineRefs.current[i] = el)} style={style || undefined}>
        {body}
      </div>
    );
  };

  const btn = { background: C.input, border: `1px solid ${C.border}`, color: C.text, padding: "3px 8px", borderRadius: "4px", cursor: "pointer", fontFamily: "inherit", fontSize: "11px" };

  return (
    <div style={{ display: "flex", flexDirection: "column", gap: "8px", minHeight: 0 }}>
      <div style={{ position: "sticky", top: 0, zIndex: 2, background: "inherit", display: "flex", flexDirection: "column", gap: "6px", paddingBottom: "6px", borderBottom: `1px solid ${C.border}` }}>
        <div style={{ display: "flex", gap: "6px", alignItems: "center" }}>
          <input
            type="search"
            value={query}
            placeholder="Find in diagnostics (pod, error, OOMKilled, ...)"
            onChange={(e) => setQuery(e.target.value)}
            onKeyDown={(e) => { if (e.key === "Enter") step(e.shiftKey ? -1 : 1); }}
            style={{ flex: 1, minWidth: 0, background: C.input, border: `1px solid ${C.border}`, color: C.text, borderRadius: "4px", padding: "5px 8px", fontFamily: "var(--font-sans, inherit)", fontSize: "12px" }}
          />
          <span style={{ color: C.muted, fontSize: "11px", whiteSpace: "nowrap" }}>
            {query.trim() ? (matches.length ? `${current + 1} of ${matches.length}` : "no matches") : ""}
          </span>
          <button type="button" style={btn} onClick={() => step(-1)} disabled={!matches.length} title="Previous (Shift+Enter)">↑</button>
          <button type="button" style={btn} onClick={() => step(1)} disabled={!matches.length} title="Next (Enter)">↓</button>
        </div>
        {present.length > 0 && (
          <div style={{ display: "flex", gap: "6px", flexWrap: "wrap" }}>
            {present.map(([label, name]) => {
              const n = sections.filter((s) => s.label === label).length;
              return (
                <button key={label} type="button" style={btn} onClick={() => jump(label)} title={n > 1 ? `Click again for the next one (${n})` : undefined}>
                  {name}{n > 1 ? ` · ${n}` : ""}
                </button>
              );
            })}
          </div>
        )}
      </div>
      <div style={{ whiteSpace: "pre-wrap", fontFamily: "var(--font-monospace, monospace)", fontSize: "12px", lineHeight: 1.5, color: C.text }}>
        {lines.map(renderLine)}
      </div>
    </div>
  );
}
