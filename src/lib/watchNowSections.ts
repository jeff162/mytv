/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Watch Now sections ---
// Decides which Watch Now section a show is listed in and the order. The
// Flutter client mirrors these rules in `watch_now_sections.dart`, and the
// shared fixture `test/fixtures/show-parity.json` holds both to the same
// result, so change them together.
// - Available: watching shows that are not archived or suspended and are
//   not caught up, most recently watched (else added) first. A caught-up show
//   comes back by itself, however many episodes have aired.
// - Caught Up: watching shows that are not archived or suspended and have
//   nothing to watch, grouped by what they wait for. A future date is Coming,
//   even for a show TMDB calls ended; then Ended; the rest have No date yet.
//   Coming is by date then title, the others by title, ties by id.
// - New Releases: archived shows, and watching shows on a paused source, with
//   something new (see hasNewContent); a suspended show counts only what aired
//   after the suspension. Listed in the order the shows arrive, most recently
//   changed first.
// - Movies are in none of them: they have their own view (movieAvailability.ts).

import { compareLibraryNames, type AnnotatedShow } from "./libraryGroups";
import { isMovie } from "./titleIdentity";
import type { Show } from "./types";
import { isWatchingStatus } from "./showStatus";
import { getUpcoming } from "./upcoming";
import {
  hasNewContent,
  hasNewContentSince,
  isCaughtUp,
  parseTmdbData,
  todayCalendarDate,
} from "./utils";

export function isActiveWatching(show: AnnotatedShow) {
  return !show.isArchived && !show.isSuspended && isWatchingStatus(show.status);
}

export function isAvailableNow(show: AnnotatedShow): boolean {
  return !isMovie(show) && isActiveWatching(show) && !isCaughtUp(show);
}

export function isWaiting(show: AnnotatedShow): boolean {
  return !isMovie(show) && isActiveWatching(show) && isCaughtUp(show);
}

export type CaughtUpGroup = "coming" | "noDate" | "ended";

export function caughtUpGroup(show: Show, today = todayCalendarDate()): CaughtUpGroup {
  if (getUpcoming(show, today)?.date) return "coming";
  const status = parseTmdbData(show.tmdbData)?.status;
  return status === "Ended" || status === "Canceled" ? "ended" : "noDate";
}

export function caughtUpGroups<T extends AnnotatedShow>(
  shows: T[],
  today = todayCalendarDate(),
): Record<CaughtUpGroup, T[]> {
  const date = (show: T) => getUpcoming(show, today)?.date ?? "";
  const order = (a: T, b: T) =>
    (date(a) === date(b) ? 0 : date(a) < date(b) ? -1 : 1) ||
    compareLibraryNames(a.title, b.title) ||
    (a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
  const waiting = shows.filter(isWaiting).sort(order);
  const group = (key: CaughtUpGroup) =>
    waiting.filter((show) => caughtUpGroup(show, today) === key);
  return { coming: group("coming"), noDate: group("noDate"), ended: group("ended") };
}

// The latest aired episode when the show is listed under New Releases (what
// Dismiss acknowledges), otherwise false.
export function newReleaseEpisode(show: AnnotatedShow) {
  if (isMovie(show) || isActiveWatching(show)) return false;
  return show.isSuspended ? hasNewContentSince(show, show.suspendedSince) : hasNewContent(show);
}

export function sortAvailableNow<T extends Show>(shows: T[]): T[] {
  return [...shows].sort((a, b) => {
    const timeA = a.lastWatchedAt ?? a.createdAt ?? 0;
    const timeB = b.lastWatchedAt ?? b.createdAt ?? 0;
    return timeB - timeA;
  });
}

export function watchNowSections<T extends AnnotatedShow>(shows: T[]) {
  return {
    newReleases: shows.filter((show) => !!newReleaseEpisode(show)),
    availableNow: sortAvailableNow(shows.filter(isAvailableNow)),
  };
}
