/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Daily air-date refresh ---
// A refresh asks TMDB about every title in the profile, so opening the app
// and pulling to refresh run it only when it is due; Settings' Refresh runs
// it whenever asked.
// - Due: not yet refreshed today, by this browser, for this profile. Each
//   profile has its own record because a refresh covers only that profile.
// - Only a refresh that worked is recorded. A failed one waits before it is
//   due again, so reopening a page does not repeat requests that are failing.
// - One refresh runs at a time per profile; a second request joins it.

export const RETRY_AFTER_FAILURE_MS = 15 * 60 * 1000;

export function dailyRefreshKey(profileId: string): string {
  return `mytv_last_refresh_${profileId}`;
}

export interface DailyRefreshDeps {
  // The stored day, or null. Both may throw where storage is blocked.
  read: (key: string) => string | null;
  write: (key: string, day: string) => void;
  today: () => string;
  // Milliseconds that only go up.
  elapsed: () => number;
}

export function createDailyRefresh({ read, write, today, elapsed }: DailyRefreshDeps) {
  const running = new Map<string, Promise<void>>();
  const failedAt = new Map<string, number>();

  function isDue(profileId: string): boolean {
    const failed = failedAt.get(profileId);
    if (failed !== undefined && elapsed() - failed < RETRY_AFTER_FAILURE_MS) return false;
    return read(dailyRefreshKey(profileId)) !== today();
  }

  function run(profileId: string, refresh: () => Promise<void>): Promise<void> {
    const current = running.get(profileId);
    if (current) return current;
    const day = today();
    const started = (async () => {
      try {
        await refresh();
        failedAt.delete(profileId);
        write(dailyRefreshKey(profileId), day);
      } catch (e) {
        failedAt.set(profileId, elapsed());
        throw e;
      } finally {
        running.delete(profileId);
      }
    })();
    running.set(profileId, started);
    return started;
  }

  async function runIfDue(profileId: string, refresh: () => Promise<void>): Promise<void> {
    if (isDue(profileId)) await run(profileId, refresh);
  }

  return { run, runIfDue };
}
