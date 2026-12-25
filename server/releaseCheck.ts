/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Looking for a new MyTV release, which the household can turn on in either app's About (the whole
// picture is in docs/architecture.md → "Checking for a new release").
//
// - The choice and what GitHub last said are kept on the `instance` row, for the whole household.
// - An automatic check that fails is only logged, and tried again the next day. The time of the last
//   try is kept in memory alone, so a restart tries again.
// - Only the version is kept. Clients link to the repository's own latest release, so nothing GitHub
//   sends is ever opened.

import { describeRelease } from "./buildInfo";
import { db } from "./db";
import type { InstanceRow } from "./db/types";
import { getInstanceId } from "./instance";
import { isReleaseCheckDue, readLatestRelease, type ReleaseStatus } from "../src/lib/releaseCheck";

const LOOK_INTERVAL_MS = 60 * 60 * 1000;
const GITHUB_TIMEOUT_MS = 10_000;

let attemptedAt: number | null = null;
let running: Promise<boolean> | null = null;

function stored() {
  getInstanceId(); // makes the row
  return db
    .prepare(
      "SELECT releaseCheckEnabled, releaseCheckedAt, latestRelease FROM instance WHERE singleton = 1",
    )
    .get() as Pick<InstanceRow, "releaseCheckEnabled" | "releaseCheckedAt" | "latestRelease">;
}

export async function releaseStatus(): Promise<ReleaseStatus> {
  const { version } = await describeRelease();
  const row = stored();
  return {
    enabled: row.releaseCheckEnabled === 1,
    checkedAt: row.releaseCheckedAt,
    latestVersion: row.latestRelease,
    serverVersion: version,
  };
}

export function setReleaseCheckEnabled(enabled: boolean): void {
  getInstanceId();
  db.prepare("UPDATE instance SET releaseCheckEnabled = ? WHERE singleton = 1").run(
    enabled ? 1 : 0,
  );
}

/** Asks GitHub now, and resolves to whether it named a release. Calls during a check share it. */
export function checkForRelease(): Promise<boolean> {
  running ??= askGitHub().finally(() => {
    running = null;
  });
  return running;
}

async function askGitHub(): Promise<boolean> {
  attemptedAt = Date.now();
  try {
    const { repoUrl } = await describeRelease();
    const repository = new URL(repoUrl).pathname;
    const response = await fetch(`https://api.github.com/repos${repository}/releases/latest`, {
      headers: { Accept: "application/vnd.github+json", "User-Agent": "MyTV" },
      signal: AbortSignal.timeout(GITHUB_TIMEOUT_MS),
    });
    if (!response.ok) throw new Error(`GitHub answered ${response.status}`);
    const version = readLatestRelease(await response.json());
    if (!version) throw new Error("GitHub named no release");
    getInstanceId();
    db.prepare(
      "UPDATE instance SET releaseCheckedAt = ?, latestRelease = ? WHERE singleton = 1",
    ).run(Date.now(), version);
    return true;
  } catch (error) {
    console.warn("[release] Could not check for a new release:", error);
    return false;
  }
}

export async function checkForReleaseIfDue(now = Date.now()): Promise<void> {
  const row = stored();
  if (row.releaseCheckEnabled !== 1) return;
  if (!isReleaseCheckDue(row.releaseCheckedAt, attemptedAt, now)) return;
  await checkForRelease();
}

export function startReleaseChecks(): void {
  const look = () =>
    void checkForReleaseIfDue().catch((error) => console.error("[release] Check failed:", error));
  look();
  setInterval(look, LOOK_INTERVAL_MS).unref();
}
