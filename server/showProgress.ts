/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The watched-progress conflict rule, shared by sync push and the web's
// PATCH /api/shows/:id so a stale edit gets the same answer from either.
//
// - A progress edit carries the progressVersion its client last saw.
// - If that is no longer the server's version, another client moved the
//   progress since, and the edit is rejected...
// - ...unless it moves the watch position farther ahead, which keeps
//   "higher watched progress wins" for clients that were behind.
// - An edit without a base version is from an older client and is not
//   checked here.

// Watched wins over Watch Later made without seeing it: an episode watched is
// something that happened, and Watch Later is easily chosen again. So Watch
// Later (a change to want-to-watch without a position) carries the
// progressVersion its client last saw, and is refused once the progress has
// moved on; and a progress edit takes a show put aside back to watching,
// whichever clock is later (`watchedBeatsWatchLater`).
export const STALE_WATCH_LATER = "stale show watch later";

export function isStaleWatchLater(
  incoming: { status?: unknown; currentSeason?: unknown; currentEpisode?: unknown },
  baseVersion: number | null,
  existing: ShowProgressState,
): boolean {
  return (
    incoming.status === "want-to-watch" &&
    incoming.currentSeason === undefined &&
    incoming.currentEpisode === undefined &&
    baseVersion != null &&
    baseVersion !== existing.progressVersion
  );
}

// [incoming] is a progress edit. A device sends only what it changed, so one
// that was watching already sends no status; one that moves the position and
// means Want to Watch (undoing, a restored backup) says so.
export function watchedBeatsWatchLater(
  incoming: { status?: unknown },
  existing: { status?: unknown } | null | undefined,
): boolean {
  return (
    existing?.status === "want-to-watch" &&
    (incoming.status === undefined || incoming.status === "watching")
  );
}

// The progress version decides these, so the newest-edit rule leaves them.
export const VERSIONED_PROGRESS_FIELDS: ReadonlySet<string> = new Set([
  "currentSeason",
  "currentEpisode",
  "lastWatchedAt",
]);

export const STALE_SHOW_PROGRESS = "stale show progress version";

export interface ShowProgressState {
  currentSeason: number;
  currentEpisode: number;
  progressVersion: number;
}

export function isStaleShowProgressEdit(
  incoming: { currentSeason?: unknown; currentEpisode?: unknown },
  baseVersion: number | null,
  existing: ShowProgressState,
): boolean {
  if (baseVersion == null || baseVersion === existing.progressVersion) return false;
  const season = finiteNumber(incoming.currentSeason) ?? existing.currentSeason;
  const episode = finiteNumber(incoming.currentEpisode) ?? existing.currentEpisode;
  return (
    progressPosition(season, episode) <=
    progressPosition(existing.currentSeason, existing.currentEpisode)
  );
}

function progressPosition(season: number, episode: number): number {
  return season * 10000 + episode;
}

function finiteNumber(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) ? value : null;
}
