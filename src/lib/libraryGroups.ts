/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Library membership and ordering ---
// Decides which Library section a show belongs to and the order it appears in.
// The Flutter client mirrors these rules in `library_ordering.dart`, and the
// shared fixture `test/fixtures/show-parity.json` (`library` section) holds both
// to the same result, so change them together.
// - A title is in exactly one bucket, by the first that fits: Archive, Want to
//   Watch, Suspended, then Watching. So an archived show on a paused source is
//   in the archive, and a status no bucket is for is in Watching, not hidden.
// - Want to Watch holds every movie not archived, whatever its status or
//   service, since a movie is never partway.
// - Titles and group names sort case-insensitively and accent-aware, so
//   "Émile" sorts with E and "fubo" sorts before "Hulu".
// - Archive splits into "Completed" (alphabetical; `isCompletedArchive`,
//   which also picks the card's badge) and "Finished Early" (every other
//   archived show, so none is hidden; most recently watched first, then
//   alphabetical, so ties sort the same in both clients).
// - Suspended holds only watching shows. A show to watch later stays in Want
//   to Watch on a paused source, which would otherwise take it out of the list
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

export type LibraryBucket = "wantToWatch" | "watching" | "suspended" | "archive";

function libraryBucket(show: AnnotatedShow): LibraryBucket {
  if (show.isArchived) return "archive";
  if (isMovie(show) || show.status === "want-to-watch") return "wantToWatch";
  return show.isSuspended ? "suspended" : "watching";
}

export function libraryBuckets<T extends AnnotatedShow>(shows: T[]): Record<LibraryBucket, T[]> {
  const inBucket = (bucket: LibraryBucket) =>
    shows.filter((show) => libraryBucket(show) === bucket);
  return {
    wantToWatch: inBucket("wantToWatch"),
    watching: inBucket("watching"),
    suspended: inBucket("suspended"),
    archive: inBucket("archive"),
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
