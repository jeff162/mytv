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
