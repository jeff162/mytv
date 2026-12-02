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

// A status from before want-to-watch (server migration 37, Flutter database
// 13, backup format 8). Copies of it there and here must not change after
// the fact, so a later change of meaning is a new conversion.
export function convertedStatus(show: {
  status: string | null | undefined;
  isArchived: boolean;
  isMovie: boolean;
  hasAired: boolean;
  currentSeason: number | null | undefined;
  currentEpisode: number | null | undefined;
  lastWatchedAt: number | null | undefined;
}): string {
  const status = show.status ?? "watching";
  if (show.isArchived) return status === "caught-up" ? "completed" : status;
  if (show.isMovie) return "want-to-watch";
  if (status === "caught-up") return show.hasAired ? "watching" : "caught-up";
  const started =
    (show.currentEpisode ?? 0) > 0 || (show.currentSeason ?? 1) > 1 || !!show.lastWatchedAt;
  return started ? "watching" : "want-to-watch";
}

// --- startedAt ---
// When the user started watching a show, in epoch milliseconds, which decides
// the specials that count (_startedAt_ in docs/backlog/watched-episodes.md).
// Flutter's `ShowStatus.startedAtAfter` is the same.
// - Set the first time a show is being watched, however that happened: each
//   client sets it with the edit, and the server on any write that lacks it,
//   so no path can miss it.
// - It never changes afterwards. Watch Later, archiving and starting again all
//   keep it.
// - Where copies disagree, the earlier wins (`earlierStartedAt`), because both
//   are claims about a first time. So it is merged apart from the newest-edit
//   rule the other fields follow.

interface StartedAtShow {
  startedAt?: number | null;
  status?: string | null;
  isArchived?: boolean | number | null;
  mediaType?: string | null;
}

// A show's startedAt once an edit made at `now` has left it as `show`.
export function startedAtAfter(show: StartedAtShow, now: number): number | null {
  if (isStartedAt(show.startedAt)) return show.startedAt;
  const watching = show.mediaType !== "movie" && !show.isArchived && isWatchingStatus(show.status);
  return watching ? now : null;
}

// The startedAt an edit made at `now` leaves on a stored show: the earlier of
// the stored one and any the edit brings, or else `now` when the edit leaves
// the show being watched.
export function startedAtOfEdit(
  stored: StartedAtShow,
  edit: StartedAtShow,
  now: number,
): number | null {
  const pick = <K extends keyof StartedAtShow>(key: K) =>
    edit[key] !== undefined ? edit[key] : stored[key];
  return startedAtAfter(
    {
      startedAt: earlierStartedAt(stored.startedAt, edit.startedAt),
      status: pick("status"),
      isArchived: pick("isArchived"),
      mediaType: pick("mediaType"),
    },
    now,
  );
}

export function earlierStartedAt(a: unknown, b: unknown): number | null {
  if (!isStartedAt(a)) return isStartedAt(b) ? b : null;
  return isStartedAt(b) ? Math.min(a, b) : a;
}

export function isStartedAt(value: unknown): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0;
}

// Whether a show from before startedAt had been started, which then gets the
// time of the conversion (server migration 40, Flutter database 16, backup
// format 10): anything but Want to Watch, or one with a position or a watch
// time. A movie has none.
export function startedBeforeStartedAt(show: {
  status: string | null | undefined;
  mediaType: string | null | undefined;
  currentSeason: number | null | undefined;
  currentEpisode: number | null | undefined;
  lastWatchedAt: number | null | undefined;
}): boolean {
  if (show.mediaType === "movie") return false;
  return (
    show.status !== "want-to-watch" ||
    (show.currentEpisode ?? 0) > 0 ||
    (show.currentSeason ?? 1) > 1 ||
    !!show.lastWatchedAt
  );
}
