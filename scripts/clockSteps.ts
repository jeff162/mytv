/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Watches for the system clock stepping back during a test run, which it
// does repeatedly under WSL. The newest edit wins in sync, so an edit made
// just after a step looks older than the one before it and is dropped.

const CHECK_EVERY_MS = 100;
// Date.now() is in whole milliseconds, so a smaller difference is rounding.
const ROUNDING_MS = 2;

export interface ClockSteps {
  count: number;
  largestMs: number;
}

/**
 * Compares the system clock with one that only counts forward. Each check
 * reads the forward clock on both sides of the system clock, so a pause
 * between the reads is not taken for a step.
 */
export function clockStepChecker(
  systemNow: () => number = Date.now,
  forwardNow: () => number = () => performance.now(),
): { check: () => void; steps: ClockSteps } {
  const steps: ClockSteps = { count: 0, largestMs: 0 };
  const read = () => {
    const before = forwardNow();
    const system = systemNow();
    const after = forwardNow();
    return { least: system - after, most: system - before };
  };
  let last = read();
  return {
    steps,
    check: () => {
      const current = read();
      const back = last.least - current.most;
      if (back > ROUNDING_MS) {
        steps.count += 1;
        steps.largestMs = Math.max(steps.largestMs, back);
      }
      last = current;
    },
  };
}

/** Starts watching; the function returned stops and gives what was seen. */
export function watchClock(): () => ClockSteps {
  const { check, steps } = clockStepChecker();
  const timer = setInterval(check, CHECK_EVERY_MS);
  return () => {
    clearInterval(timer);
    check();
    return steps;
  };
}

/** What to print after a failed run. */
export function clockStepMessage({ count, largestMs }: ClockSteps): string {
  if (count === 0) {
    return "The system clock did not step back during this run, so it did not cause the failure.";
  }
  const times = count === 1 ? "once" : `${count} times`;
  return (
    `The system clock stepped back ${times} during this run, by up to ${(largestMs / 1000).toFixed(3)} s.\n` +
    "That can fail a test that depends on which edit is newer, so run it again. If the same test\n" +
    "fails this way again, fix its timing (see scripts/crossClientTest.ts)."
  );
}
