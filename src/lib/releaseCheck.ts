/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The rules for looking for a new MyTV release, used by the server and the web app. Flutter's copy
// is clients/flutter/lib/src/update/release_check.dart; test/fixtures/release-check.json holds the
// two together.

// What `GET /api/release-check` answers (server/routes/releaseCheck.ts).
export interface ReleaseStatus {
  enabled: boolean;
  // When GitHub last answered, or null.
  checkedAt: number | null;
  // The newest release GitHub named then, such as "0.7.0", or null.
  latestVersion: string | null;
  serverVersion: string;
  // Only on the answer to a check: GitHub could not be asked, or named no release.
  checkFailed?: boolean;
}

export const RELEASE_CHECK_INTERVAL_MS = 7 * 24 * 60 * 60 * 1000;
export const RELEASE_RETRY_INTERVAL_MS = 24 * 60 * 60 * 1000;

function parseVersion(version: string): number[] | null {
  const match = /^v?(\d+)\.(\d+)\.(\d+)$/.exec(version);
  return match && match.slice(1).map(Number);
}

/** The version in GitHub's answer for the latest release, or null when it names no full release. */
export function readLatestRelease(answer: unknown): string | null {
  if (typeof answer !== "object" || answer === null) return null;
  const { tag_name: tag, draft, prerelease } = answer as Record<string, unknown>;
  if (typeof tag !== "string" || draft === true || prerelease === true) return null;
  return parseVersion(tag)?.join(".") ?? null;
}

/** False when either version can't be read, since there is then nothing sure to announce. */
export function isNewerVersion(candidate: string | null, running: string): boolean {
  const a = candidate === null ? null : parseVersion(candidate);
  const b = parseVersion(running);
  if (!a || !b) return false;
  const differs = a.findIndex((part, i) => part !== b[i]);
  return differs >= 0 && a[differs] > b[differs];
}

/**
 * Whether an automatic check is due: a week after GitHub last answered, and a day after it was last
 * asked. The distance counts in both directions, so a time stored while the clock was wrong can't
 * put checks off for good.
 */
export function isReleaseCheckDue(
  checkedAt: number | null,
  attemptedAt: number | null,
  now: number,
): boolean {
  const passed = (since: number | null, interval: number) =>
    since === null || Math.abs(now - since) >= interval;
  return (
    passed(checkedAt, RELEASE_CHECK_INTERVAL_MS) && passed(attemptedAt, RELEASE_RETRY_INTERVAL_MS)
  );
}
