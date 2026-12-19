// Run: node --test ui/frontend/tests/runTimer.test.mjs
import test from "node:test";
import assert from "node:assert/strict";
import {
  withRunTimer,
  finishRunTimer,
  formatDuration,
  runTimerLine,
} from "../src/hooks/runTimer.js";

const run = (extra = {}) => ({
  type: "DATABASE",
  name: "KUBERNETES",
  action: "DEPLOY",
  logStream: "x",
  timed: true,
  ...extra,
});

test("untimed entries are left alone", () => {
  const e = { type: "ABORT", name: "X", action: "Y", logStream: "z" };
  assert.equal(withRunTimer(null, e, 1000), e);
  assert.equal(withRunTimer(null, null, 1000), null);
  assert.equal(runTimerLine(e, 5000), "");
});

test("start time carries forward within one run", () => {
  const a = withRunTimer(null, run(), 1000);
  assert.equal(a.startedAt, 1000);
  const b = withRunTimer(a, run({ logStream: "more" }), 9000);
  assert.equal(b.startedAt, 1000);
  assert.equal(b.finishedAt, undefined);
});

test("a different action or a finished run starts a new clock", () => {
  const a = withRunTimer(null, run(), 1000);
  const other = withRunTimer(a, run({ action: "DESTROY" }), 5000);
  assert.equal(other.startedAt, 5000);
  const done = finishRunTimer(a, "success", 4000);
  const again = withRunTimer(done, run(), 7000);
  assert.equal(again.startedAt, 7000);
});

test("backend start time wins when given", () => {
  const a = withRunTimer(null, run(), 1000);
  const b = withRunTimer(a, run({ startedAt: 500 }), 2000);
  assert.equal(b.startedAt, 500);
});

test("a terminal status stops the clock (environment actions)", () => {
  const a = withRunTimer(null, run({ status: "running" }), 1000);
  assert.equal(a.finishedAt, undefined);
  const b = withRunTimer(a, run({ status: "success" }), 61000);
  assert.equal(b.finishedAt, 61000);
  assert.match(runTimerLine(b, 99999), /finished in 1m 00s$/);
});

test("finishRunTimer is idempotent", () => {
  const a = withRunTimer(null, run(), 1000);
  const b = finishRunTimer(a, "error", 3000);
  const c = finishRunTimer(b, "success", 9000);
  assert.equal(c.finishedAt, 3000);
  assert.match(runTimerLine(c, 0), /failed after 2s$/);
  assert.equal(finishRunTimer(null, "x", 1), null);
});

test("timeout and running wording", () => {
  const a = withRunTimer(null, run(), 0);
  assert.match(runTimerLine(a, 125000), /· running 2m 05s$/);
  const t = finishRunTimer(a, "timeout", 7200000);
  assert.match(runTimerLine(t, 0), /stopped watching after 2h 00m 00s/);
});

test("formatDuration", () => {
  assert.equal(formatDuration(0), "0s");
  assert.equal(formatDuration(59999), "59s");
  assert.equal(formatDuration(872000), "14m 32s");
  assert.equal(formatDuration(3725000), "1h 02m 05s");
  assert.equal(formatDuration(-5), "0s");
});
