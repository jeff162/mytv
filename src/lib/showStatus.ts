/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Show status ---
// A show's status is what its user has decided about it (_Show status_ in
// docs/architecture.md). Flutter's `show_status.dart` is the same, and
// `test/fixtures/show-status.json` holds both to it.
// - want-to-watch: interested, not following it now. Also where an unwatched
//   movie stays, since a movie is never partway.
// - watching: following it, with or without an episode to watch.
// - caught-up: watching a show TMDB cannot say has aired anything, whose
//   user says there is nothing to watch. With TMDB data it reads as
//   watching, and caught up is worked out (`isCaughtUp`).
// - completed, archived: archived (`isArchived`), finished or early.

import type { ShowStatus } from "./types";

export const SHOW_STATUSES: readonly ShowStatus[] = [
  "want-to-watch",
  "watching",
  "caught-up",
  "completed",
  "archived",
];

// The server refuses any other status from every entry point, because a show
// whose status is none of these is on neither Watch Now nor Library.
export function isShowStatus(value: unknown): value is ShowStatus {
  return typeof value === "string" && (SHOW_STATUSES as readonly string[]).includes(value);
}

export const SHOW_STATUS_ERROR = `status must be one of ${SHOW_STATUSES.join(", ")}`;

export function isWatchingStatus(status: string | null | undefined): boolean {
  return status === "watching" || status === "caught-up";
}

// A title being added: Want to Watch unless its user starts it, by saying
// so, by a position in it or by being caught up.
export function addedStatus(added: {
  isMovie: boolean;
  start: boolean;
  caughtUp: boolean;
  hasAired: boolean;
  episode: number;
  season: number;
  firstSeason: number;
}): ShowStatus {
  if (added.isMovie) return "want-to-watch";
  if (added.caughtUp) return added.hasAired ? "watching" : "caught-up";
  if (added.start || added.episode > 0 || added.season > added.firstSeason) return "watching";
  return "want-to-watch";
}

// Where a title being added starts: where its user put it, or the latest
// aired episode when they are caught up. A special never moves the position
// (docs/architecture.md, Specials), so caught up on a show with only
// specials aired starts at the first regular season; being caught up records
// the special, which sets them aside. A movie keeps the default, which
// nothing reads, whatever the form held for an earlier TV result.
export function addedPosition(added: {
  isMovie: boolean;
  caughtUp: boolean;
  latest: { season: number; episode: number } | null;
  season: number;
  episode: number;
  firstSeason: number;
}): { season: number; episode: number } {
  if (added.isMovie) return { season: 1, episode: 0 };
  if (added.caughtUp && added.latest) {
    return added.latest.season > 0
      ? { season: added.latest.season, episode: added.latest.episode }
      : { season: added.firstSeason, episode: 0 };
  }
  return { season: added.season, episode: added.episode };
}

// Update Progress: a new position starts a show not being watched, and says
// there is more of one with nothing aired known. An archived show keeps its
// status, which says how it was archived.
export function statusAfterProgress(progress: {
  status: ShowStatus;
  isArchived: boolean;
  moved: boolean;
  caughtUp: boolean;
  hasAired: boolean;
}): ShowStatus {
  if (progress.isArchived) return progress.status;
  if (progress.caughtUp) return progress.hasAired ? "watching" : "caught-up";
  return progress.moved ? "watching" : progress.status;
}
