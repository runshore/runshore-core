// Run: node --test ui/frontend/tests/activityHistory.test.mjs
import test from "node:test";
import assert from "node:assert/strict";
import {
  HISTORY_LIMIT,
  STORAGE_KEY,
  runId,
  recordEntry,
  updateEntry,
  saveHistory,
  loadHistory,
  runLabel,
} from "../src/hooks/activityHistory.js";

const run = (action, startedAt, extra = {}) => ({
  type: "OBSERVABILITY",
  name: "NEW RELIC",
  action,
  timed: true,
  timerKey: `OBSERVABILITY|NEW RELIC|${action}`,
  startedAt,
  logStream: `${action} log`,
  ...extra,
});

const memoryStorage = () => {
  const data = {};
  return {
    getItem: (k) => (k in data ? data[k] : null),
    setItem: (k, v) => { data[k] = String(v); },
    data,
  };
};

test("a new run does not replace the previous one", () => {
  let list = recordEntry([], run("DEPLOY", 1000, { finishedAt: 2000, finalStatus: "success" }));
  list = recordEntry(list, run("DESTROY", 3000));
  assert.equal(list.length, 2);
  assert.equal(list[0].action, "DESTROY");
  assert.equal(list[1].action, "DEPLOY");
  assert.equal(list[1].logStream, "DEPLOY log");
});

test("updates of the same run change it in place", () => {
  let list = recordEntry([], run("DEPLOY", 1000));
  list = recordEntry(list, run("DEPLOY", 1000, { logStream: "more output" }));
  assert.equal(list.length, 1);
  assert.equal(list[0].logStream, "more output");
});

test("one-off messages are not stored", () => {
  const list = recordEntry([run("DEPLOY", 1000)], { type: "INFO", logStream: "hello" });
  assert.equal(list.length, 1);
});

test("history keeps the newest HISTORY_LIMIT runs", () => {
  let list = [];
  for (let i = 0; i < HISTORY_LIMIT + 5; i += 1) list = recordEntry(list, run("DEPLOY", i));
  assert.equal(list.length, HISTORY_LIMIT);
  assert.equal(list[0].startedAt, HISTORY_LIMIT + 4);
});

test("updateEntry stops the clock on the stored copy", () => {
  const list = [run("DESTROY", 3000), run("DEPLOY", 1000)];
  const done = { ...list[1], finishedAt: 2000, finalStatus: "success" };
  const next = updateEntry(list, done);
  assert.equal(next[1].finalStatus, "success");
  assert.equal(next[0], list[0]);
});

test("history survives a reload; unfinished runs are marked, not shown running", () => {
  const store = memoryStorage();
  const byScope = {
    kubernetes: [run("DESTROY", 3000), run("DEPLOY", 1000, { finishedAt: 2000, finalStatus: "success" })],
  };
  assert.equal(saveHistory(byScope, store), true);
  assert.ok(STORAGE_KEY in store.data);
  const loaded = loadHistory(store, 5000);
  assert.equal(loaded.kubernetes.length, 2);
  assert.equal(loaded.kubernetes[0].finalStatus, "reloaded");
  assert.equal(loaded.kubernetes[0].finishedAt, 5000);
  assert.match(loaded.kubernetes[0].logStream, /runtime\/executions/);
  assert.equal(loaded.kubernetes[1].finalStatus, "success");
});

test("very long logs are trimmed when saved, newest output kept", () => {
  const store = memoryStorage();
  const long = "x".repeat(200000) + "END";
  saveHistory({ aws: [run("DEPLOY", 1, { finishedAt: 2, logStream: long })] }, store);
  const loaded = loadHistory(store);
  assert.ok(loaded.aws[0].logStream.length < 160000);
  assert.ok(loaded.aws[0].logStream.endsWith("END"));
});

test("broken or blocked storage never throws", () => {
  const throwing = { getItem() { throw new Error("blocked"); }, setItem() { throw new Error("quota"); } };
  assert.deepEqual(loadHistory(throwing), {});
  assert.equal(saveHistory({ kubernetes: [run("DEPLOY", 1)] }, throwing), false);
  assert.deepEqual(loadHistory({ getItem: () => "{not json" }), {});
});

test("labels and ids", () => {
  assert.equal(runId({ type: "X", logStream: "a" }), null);
  assert.match(runLabel(run("DEPLOY", Date.UTC(2026, 10, 13, 15, 31, 41), { finishedAt: 1, finalStatus: "success" })), /NEW RELIC DEPLOY · success$/);
  assert.match(runLabel(run("DESTROY", 1)), /running$/);
});
