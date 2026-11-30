import assert from "node:assert/strict";
import test from "node:test";

import { createDailyRefresh, RETRY_AFTER_FAILURE_MS } from "../../src/lib/dailyRefresh";

function setup() {
  const stored = new Map<string, string>();
  const state = { day: "2026-11-30", elapsed: 0, calls: 0, fail: false };
  const daily = createDailyRefresh({
    read: (key) => stored.get(key) ?? null,
    write: (key, day) => stored.set(key, day),
    today: () => state.day,
    elapsed: () => state.elapsed,
  });
  const refresh = async () => {
    state.calls++;
    if (state.fail) throw new Error("TMDB is down");
  };
  return { state, daily, refresh };
}

test("repeated pulls refresh once a day, and Refresh always does", async () => {
  const { state, daily, refresh } = setup();
  for (let pull = 0; pull < 3; pull++) await daily.runIfDue("a", refresh);
  assert.equal(state.calls, 1);
  await daily.run("a", refresh);
  assert.equal(state.calls, 2);
  state.day = "2026-12-01";
  await daily.runIfDue("a", refresh);
  assert.equal(state.calls, 3);
});

test("each profile has its own record", async () => {
  const { state, daily, refresh } = setup();
  await daily.runIfDue("a", refresh);
  await daily.runIfDue("b", refresh);
  assert.equal(state.calls, 2);
});

test("a failed refresh is not recorded, and waits before it is due again", async () => {
  const { state, daily, refresh } = setup();
  state.fail = true;
  await assert.rejects(daily.runIfDue("a", refresh));
  state.fail = false;
  await daily.runIfDue("a", refresh);
  assert.equal(state.calls, 1);
  state.elapsed = RETRY_AFTER_FAILURE_MS;
  await daily.runIfDue("a", refresh);
  assert.equal(state.calls, 2);
});

test("a request during a refresh joins it", async () => {
  const { state, daily, refresh } = setup();
  await Promise.all([
    daily.run("a", refresh),
    daily.run("a", refresh),
    daily.runIfDue("a", refresh),
  ]);
  assert.equal(state.calls, 1);
});
