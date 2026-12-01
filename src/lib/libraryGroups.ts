/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Library membership and ordering ---
// Decides which Library section a show belongs to and the order it appears in.
// The Flutter client mirrors these rules in `library_ordering.dart`, and the
// shared fixture `test/fixtures/show-parity.json` (`library` section) holds both
// to the same result, so change them together.
// - Archived wins over suspended: an archived show on a paused source is in
//   the archive, not the suspended section.
// - Titles and group names sort case-insensitively and accent-aware, so
//   "Émile" sorts with E and "fubo" sorts before "Hulu".
// - Archive splits into "Completed" (alphabetical; `isCompletedArchive`,
//   which also picks the card's badge) and "Finished Early" (every other
//   archived show, so none is hidden; most recently watched first, then
//   alphabetical, so ties sort the same in both clients).
// - Suspended holds only watching shows. A show to watch later stays in
//   Active on a paused source, which would otherwise take it out of the list
//   of what to watch next.
// - Suspended shows group by the name shown on the card (carrier or alias
//   root), those with something to watch first within a group, then
//   alphabetical.

import { getBlockingSource, getDisplaySourceName, getSourceByServiceName } from "./sourceGraph";
import { isMovie } from "./titleIdentity";
import type { Show, Source } from "./types";
import { isCaughtUp, isCompletedArchive } from "./utils";

// A show with `isSuspended` computed from whether its `service`
// matches a source whose `isActive === 0`.
export interface AnnotatedShow extends Show {
  isSuspended: boolean;
  suspendedSince: number | null;
}

export function annotateShows(shows: Show[], sources: Source[]): AnnotatedShow[] {
  return shows.map((show) => {
    const source = getSourceByServiceName(sources, show.service);
    const blockingSource = source ? getBlockingSource(source, sources) : null;
    return {
      ...show,
      isSuspended: !!blockingSource,
      suspendedSince: blockingSource?.suspendedAt ?? null,
    };
  });
}

export function compareLibraryNames(a: string, b: string) {
  return a.localeCompare(b);
}

export function sortByTitle<T extends Show>(shows: T[]): T[] {
  return [...shows].sort((a, b) => compareLibraryNames(a.title, b.title));
}

function isSuspendedShow(show: AnnotatedShow) {
  return show.isSuspended && show.status !== "want-to-watch";
}

// Active and Suspended hold shows only: a movie not yet watched lives on
// Watch Now's Movies view, and a watched one in the archive with the shows.
export function libraryBuckets<T extends AnnotatedShow>(shows: T[]) {
  return {
    active: shows.filter((s) => !s.isArchived && !isSuspendedShow(s) && !isMovie(s)),
    suspended: shows.filter((s) => !s.isArchived && isSuspendedShow(s) && !isMovie(s)),
    archived: shows.filter((s) => !!s.isArchived),
  };
}

export function groupSuspendedShows<T extends Show>(shows: T[], sources: Source[]) {
  const groups = new Map<string, T[]>();
  for (const show of shows) {
    const name = getDisplaySourceName(show.service, sources) || "Other";
    const group = groups.get(name);
    if (group) group.push(show);
    else groups.set(name, [show]);
  }

  return [...groups.keys()].sort(compareLibraryNames).map((name) => ({
    name,
    shows: [...groups.get(name)!].sort((a, b) => {
      const byCaughtUp = Number(isCaughtUp(a)) - Number(isCaughtUp(b));
      if (byCaughtUp !== 0) return byCaughtUp;
      return compareLibraryNames(a.title, b.title);
    }),
  }));
}

export function groupArchivedShows<T extends Show>(shows: T[]) {
  const finishedEarly = shows
    .filter((s) => !isCompletedArchive(s))
    .sort((a, b) => {
      const aTime = a.lastWatchedAt ?? 0;
      const bTime = b.lastWatchedAt ?? 0;
      return bTime - aTime || compareLibraryNames(a.title, b.title);
    });
  const completed = sortByTitle(shows.filter(isCompletedArchive));
  return { finishedEarly, completed };
}
