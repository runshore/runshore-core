// Which search Ask AI is using (RunShore 2, r5 phase 8c).
// GET /api/v1/ai/search-status returns { search, reason, message, docs }. Only fixed
// reason codes are accepted and the text shown comes from this table, never from the
// server's free text, so nothing from the machine can reach the screen.

const REASONS = {
  ok: { meaning: true, text: "Search: keywords + meaning (the embedding service is on)." },
  configured_keyword: { meaning: false, text: "Search: keywords only (set in the configuration)." },
  no_index: { meaning: false, text: "Search: keywords only (this install has no meaning index)." },
  tei_off: { meaning: false, text: "Search: keywords only (the embedding service is off)." },
  paused: { meaning: false, text: "Search: keywords only for a moment (the embedding service stopped answering; it is retried automatically)." },
  model_mismatch: { meaning: false, text: "Search: keywords only (the embedding service does not match the index)." },
};

const DOCS_PATH = "docs/ask-ai-search.md";

// Returns null when the response is not understood: the tab then shows nothing.
export function normalizeSearchStatus(data) {
  if (!data || typeof data !== "object") return null;
  const entry = typeof data.reason === "string" && Object.hasOwn(REASONS, data.reason) ? REASONS[data.reason] : null;
  if (!entry) return null;
  return {
    meaning: entry.meaning,
    text: entry.text,
    hint: entry.meaning ? "" : `What is this? See ${DOCS_PATH}`,
    tone: entry.meaning ? "good" : "plain",
  };
}
