// Knowledge-base citations for Ask AI answers (RunShore 2, r5 phase 5).
// The backend lists the passages search_runbooks returned (file, heading, line range)
// and the file paths the answer names that were never retrieved. These helpers
// validate that data before it is shown; nothing here is rendered as HTML or a link.

const PATH_RE = /^(docs|support|scripts|knowledge|learning|platform)\/[A-Za-z0-9_./ -]+$/;
const MAX_ITEMS = 12;

const isPath = (value) =>
  typeof value === "string" && value.length <= 200 && !value.includes("..") && PATH_RE.test(value);

export function normalizeKnowledgeSources(data) {
  const raw = Array.isArray(data?.knowledge_sources) ? data.knowledge_sources : [];
  const sources = [];
  for (const item of raw) {
    if (!item || !isPath(item.file)) continue;
    const start = Number.isInteger(item.line_start) && item.line_start > 0 ? item.line_start : 0;
    const end = Number.isInteger(item.line_end) && item.line_end >= start ? item.line_end : start;
    sources.push({
      file: item.file,
      heading: typeof item.heading === "string" ? item.heading.slice(0, 120) : "",
      lineStart: start,
      lineEnd: end,
      cited: item.cited === true,
    });
    if (sources.length >= MAX_ITEMS) break;
  }
  const unverified = (Array.isArray(data?.unverified_sources) ? data.unverified_sources : [])
    .filter(isPath)
    .slice(0, 5);
  return {
    cited: sources.filter((s) => s.cited),
    searched: sources.filter((s) => !s.cited),
    unverified,
    weak: data?.evidence_strength === "weak",
  };
}

export function sourceLabel(source) {
  const heading = source.heading ? ` \u00a7 ${source.heading}` : "";
  let lines = "";
  if (source.lineStart > 0) {
    lines = source.lineEnd > source.lineStart ? `, lines ${source.lineStart}\u2013${source.lineEnd}` : `, line ${source.lineStart}`;
  }
  return `${source.file}${heading}${lines}`;
}
