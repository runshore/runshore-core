// Run: node --test ui/frontend/tests/knowledgeSources.test.mjs
import test from "node:test";
import assert from "node:assert/strict";
import { normalizeKnowledgeSources, sourceLabel } from "../src/components/knowledgeSources.js";

test("splits cited and searched passages and keeps file, heading and lines", () => {
  const out = normalizeKnowledgeSources({
    knowledge_sources: [
      { file: "docs/troubleshooting/disk-space.md", heading: "Check node disk space", line_start: 5, line_end: 14, cited: true },
      { file: "docs/CLIENT_SETUP.md", heading: "", line_start: 3, line_end: 9, cited: false },
    ],
    unverified_sources: ["docs/made-up-guide.md"],
  });
  assert.equal(out.cited.length, 1);
  assert.equal(out.searched.length, 1);
  assert.deepEqual(out.unverified, ["docs/made-up-guide.md"]);
  assert.equal(sourceLabel(out.cited[0]), "docs/troubleshooting/disk-space.md \u00a7 Check node disk space, lines 5\u201314");
  assert.equal(sourceLabel(out.searched[0]), "docs/CLIENT_SETUP.md, lines 3\u20139");
});

test("a single line is labelled as one line", () => {
  const out = normalizeKnowledgeSources({ knowledge_sources: [{ file: "support/free_docker_space.sh", line_start: 7, line_end: 7, cited: true }] });
  assert.equal(sourceLabel(out.cited[0]), "support/free_docker_space.sh, line 7");
});

test("rejects URLs, parent paths, absolute paths and junk", () => {
  const out = normalizeKnowledgeSources({
    knowledge_sources: [
      { file: "https://evil.example/x.md", cited: true },
      { file: "docs/../../etc/passwd", cited: true },
      { file: "/etc/passwd", cited: true },
      { file: 42, cited: true },
      null,
    ],
    unverified_sources: ["javascript:alert(1)", "docs/../x.md", "docs/ok.md"],
  });
  assert.equal(out.cited.length, 0);
  assert.equal(out.searched.length, 0);
  assert.deepEqual(out.unverified, ["docs/ok.md"]);
});

test("missing or malformed data gives empty lists", () => {
  for (const data of [undefined, null, {}, { knowledge_sources: "x", unverified_sources: 3 }]) {
    const out = normalizeKnowledgeSources(data);
    assert.deepEqual(out, { cited: [], searched: [], unverified: [], weak: false });
  }
});

test("bad line numbers fall back safely", () => {
  const out = normalizeKnowledgeSources({ knowledge_sources: [{ file: "docs/a.md", line_start: -4, line_end: "x", cited: true }] });
  assert.equal(sourceLabel(out.cited[0]), "docs/a.md");
});

test("a weak-evidence answer is flagged, anything else is not", () => {
  assert.equal(normalizeKnowledgeSources({ evidence_strength: "weak" }).weak, true);
  assert.equal(normalizeKnowledgeSources({ evidence_strength: "adequate" }).weak, false);
  assert.equal(normalizeKnowledgeSources({}).weak, false);
});
