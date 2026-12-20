/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import assert from "node:assert/strict";
import { test } from "node:test";

import { clockStepChecker, clockStepMessage } from "../../scripts/clockSteps";

test("steps back are counted, and time passing or a step forward is not", () => {
  let system = 1_000_000;
  let forward = 0;
  const pass = (ms: number) => {
    system += ms;
    forward += ms;
  };
  const { check, steps } = clockStepChecker(
    () => system,
    () => forward,
  );
  pass(100);
  check();
  pass(30_000);
  check();
  system += 5000;
  check();
  assert.deepEqual(steps, { count: 0, largestMs: 0 });

  // Less than the time that passed, so the system clock still went up.
  pass(3000);
  system -= 2500;
  check();
  pass(100);
  check();
  system -= 400;
  check();
  assert.deepEqual(steps, { count: 2, largestMs: 2500 });
  assert.match(clockStepMessage(steps), /2 times .* 2\.500 s/);
});

test("a pause between the two clocks' reads is not a step back", () => {
  let now = 0;
  let pause = 0;
  const { check, steps } = clockStepChecker(
    () => {
      const read = now;
      now += pause;
      return read;
    },
    () => now,
  );
  pause = 500;
  check();
  pause = 0;
  check();
  assert.deepEqual(steps, { count: 0, largestMs: 0 });
  assert.match(clockStepMessage(steps), /did not step back/);
});
