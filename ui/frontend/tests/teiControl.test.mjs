// Run: node --test ui/frontend/tests/teiControl.test.mjs
import test from "node:test";
import assert from "node:assert/strict";
import { runTeiAction, teiActionLabel, teiToggleView, fetchTeiService } from "../src/components/teiControl.js";

const json = (body, ok = true) => ({ ok, json: async () => body });
const noSleep = () => Promise.resolve();

test("only on and off exist, and nothing else is ever sent", async () => {
  const calls = [];
  const fetchFn = async (...a) => { calls.push(a); return json({}); };
  for (const bad of ["status", "ON", "on; rm -rf /", "", undefined, null]) {
    await assert.rejects(() => runTeiAction(bad, { origin: "http://x", fetchFn }), /Unknown action/);
  }
  assert.equal(calls.length, 0);
  assert.equal(teiActionLabel("on"), "AI Search On");
  assert.equal(teiActionLabel("off"), "AI Search Off");
  assert.equal(teiActionLabel("rm"), "");
});

test("posts JSON, follows the run and returns its output", async () => {
  const seen = [];
  let polls = 0;
  const fetchFn = async (url, opts) => {
    seen.push([url, opts?.method, opts?.headers?.["Content-Type"], opts?.body]);
    if (opts?.method === "POST") return json({ execution_id: "e 1" });
    polls += 1;
    return json(polls < 3 ? { status: "running", output: `step ${polls}` } : { status: "success", output: "TEI is on" });
  };
  const updates = [];
  const r = await runTeiAction("on", { origin: "http://b", fetchFn, sleep: noSleep, onUpdate: (t, s) => updates.push([t, s]) });
  assert.deepEqual(seen[0], ["http://b/api/v1/ai/tei", "POST", "application/json", '{"action":"on"}']);
  assert.equal(seen[1][0], "http://b/api/v1/environment/status/e%201");
  assert.equal(r.ok, true);
  assert.equal(r.text, "TEI is on");
  assert.equal(updates.at(-1)[1], "done");
  assert.ok(updates.some(([t, s]) => s === "running" && t === "step 1"));
});

test("a refusal or an unreachable backend is reported, not hidden", async () => {
  const busy = await runTeiAction("off", { origin: "http://b", sleep: noSleep, fetchFn: async () => json({ error: "A search service action is already running." }, false) });
  assert.equal(busy.ok, false);
  assert.match(busy.text, /already running/);
  const down = await runTeiAction("off", { origin: "http://b", sleep: noSleep, fetchFn: async () => { throw new Error("connection refused"); } });
  assert.equal(down.ok, false);
  assert.match(down.text, /Could not reach the backend: connection refused/);
});

test("a failed script shows its error; a missed poll is retried", async () => {
  let n = 0;
  const fetchFn = async (url, opts) => {
    if (opts?.method === "POST") return json({ execution_id: "e" });
    n += 1;
    if (n === 1) throw new Error("blip");
    return json({ status: "error", error: "cluster did not answer", output: "" });
  };
  const r = await runTeiAction("on", { origin: "http://b", fetchFn, sleep: noSleep });
  assert.equal(r.ok, false);
  assert.match(r.text, /cluster did not answer/);
});

test("gives up after the time limit with a pointer to the script", async () => {
  const fetchFn = async (url, opts) => opts?.method === "POST" ? json({ execution_id: "e" }) : json({ status: "running", output: "x" });
  const r = await runTeiAction("on", { origin: "http://b", fetchFn, sleep: noSleep, intervalMs: 1, maxMs: 0 });
  assert.equal(r.ok, false);
  assert.match(r.text, /Still running after 10 minutes/);
});

test("the one button shows the state and does the opposite", () => {
  assert.deepEqual(teiToggleView("on", null), { label: "AI Search: On", action: "off", dot: "#10B981", disabled: false });
  assert.deepEqual(teiToggleView("off", null), { label: "AI Search: Off", action: "on", dot: "#6B7280", disabled: false });
  assert.equal(teiToggleView("on", "off").disabled, true);
  assert.equal(teiToggleView("off", "on").label, "AI Search: starting...");
  assert.equal(teiToggleView("on", "off").label, "AI Search: stopping...");
  for (const odd of ["unknown", undefined, null, "ON", "yes"]) {
    const v = teiToggleView(odd, null);
    assert.equal(v.action, null, `no action for ${String(odd)}`);
    assert.equal(v.disabled, true);
  }
});

test("the state comes from the read-only status and falls back to unknown", async () => {
  const calls = [];
  const ok = (service) => async (url) => { calls.push(url); return json({ service }); };
  assert.equal(await fetchTeiService("http://h:8080", ok("on")), "on");
  assert.equal(await fetchTeiService("http://h:8080", ok("off")), "off");
  assert.deepEqual(calls, ["http://h:8080/api/v1/ai/search-status", "http://h:8080/api/v1/ai/search-status"]);
  assert.equal(await fetchTeiService("x", ok("maybe")), "unknown");
  assert.equal(await fetchTeiService("x", async () => json({}, false)), "unknown");
  assert.equal(await fetchTeiService("x", async () => { throw new Error("down"); }), "unknown");
});
