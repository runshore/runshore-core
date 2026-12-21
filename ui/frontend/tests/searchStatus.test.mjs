// Run: node --test ui/frontend/tests/searchStatus.test.mjs
import test from "node:test";
import assert from "node:assert/strict";
import { normalizeSearchStatus } from "../src/components/searchStatus.js";

test("meaning search when the service is on", () => {
  const s = normalizeSearchStatus({ search: "meaning", reason: "ok", message: "x", docs: "docs/ask-ai-search.md" });
  assert.equal(s.meaning, true);
  assert.match(s.text, /keywords \+ meaning/);
  assert.equal(s.hint, "");
});

test("every keyword-only reason says so and points to the guide", () => {
  for (const reason of ["configured_keyword", "no_index", "tei_off", "paused", "model_mismatch"]) {
    const s = normalizeSearchStatus({ reason });
    assert.equal(s.meaning, false, reason);
    assert.match(s.text, /keywords only/, reason);
    assert.match(s.hint, /docs\/ask-ai-search\.md/, reason);
  }
});

test("unknown, missing or hostile responses show nothing", () => {
  assert.equal(normalizeSearchStatus(null), null);
  assert.equal(normalizeSearchStatus("ok"), null);
  assert.equal(normalizeSearchStatus({ reason: "something_new" }), null);
  assert.equal(normalizeSearchStatus({ reason: "__proto__" }), null);
  assert.equal(normalizeSearchStatus({ reason: "toString" }), null);
});

test("server text is never shown, only the fixed table", () => {
  const s = normalizeSearchStatus({ reason: "tei_off", message: "<img src=x onerror=alert(1)> http://evil.example" });
  assert.doesNotMatch(s.text + s.hint, /evil|img|onerror/);
});
