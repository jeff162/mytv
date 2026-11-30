/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Watch Now sections ---
// Decides which Watch Now section a show is listed in and the order. The
// Flutter client mirrors these rules in `watch_now_sections.dart`, and the
// shared fixture `test/fixtures/show-parity.json` holds both to the same
// result, so change them together.
// - Available Now: watching shows that are not archived or suspended and have
//   an aired episode left, most recently watched (else added) first. Without
//   TMDB season data a show counts as having nothing left.
// - New Releases: every other show with something new (see hasNewContent); a
//   suspended show counts only what aired after the suspension. Listed in the
//   order the shows arrive, most recently changed first.
// - Movies are in neither: they have their own view (movieAvailability.ts).

import type { AnnotatedShow } from "./libraryGroups";
import { isMovie } from "./titleIdentity";
import type { Show } from "./types";
import { getUnwatchedCount, hasAiredSeasonData, hasNewContent, hasNewContentSince } from "./utils";

export function isActiveWatching(show: AnnotatedShow) {
  return !show.isArchived && !show.isSuspended && show.status === "watching";
}

export function isAvailableNow(show: AnnotatedShow): boolean {
  if (isMovie(show) || !isActiveWatching(show)) return false;
  return !(getUnwatchedCount(show) === 0 && hasAiredSeasonData(show));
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
