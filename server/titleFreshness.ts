/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Which copy of a title's TMDB details is kept, and when one is fetched
// again. Pure. Flutter's `local/title_freshness.dart` has the same rules;
// test/fixtures/title-freshness.json holds both.
//
// - The newest fetch wins (`fetchedAt`). Details of unknown age replace
//   nothing, and only fill in a title that has none.
// - Where a title streams depends on the watch region, which the server and
//   each device set for themselves. A holder that asks TMDB itself keeps
//   copies for its own region. One without a TMDB key has no other way to
//   learn of new episodes, so it takes the newest from any region.

/** How old details may be before opening the app fetches them again. */
export const MAX_TITLE_AGE_MS = 20 * 60 * 60 * 1000;

/** Settings' Refresh fetches everything but titles fetched this recently. */
export const JUST_FETCHED_MS = 5 * 60 * 1000;

/** What is known of one side's copy of a title without reading its details. */
export interface TitleCopy {
  hasDetails: boolean;
  hasPoster: boolean;
  watchRegion: string | null;
  fetchedAt: number | null;
}

/** The server or a device, as a keeper of titles. */
export interface TitleHolder {
  watchRegion: string;
  /** Whether it has a TMDB key. */
  asksTmdb: boolean;
}

/** Whether [holder], which has [held], takes [offered] in its place. */
export function isNewerCopy(
  offered: TitleCopy,
  held: TitleCopy | null,
  holder: TitleHolder,
): boolean {
  if (!offered.hasDetails) return offered.hasPoster && !held?.hasDetails && !held?.hasPoster;
  if (!held?.hasDetails) return true;
  if (holder.asksTmdb) {
    if (offered.watchRegion !== holder.watchRegion) return false;
    if (held.watchRegion !== holder.watchRegion) return true;
  }
  return (
    offered.fetchedAt != null && (held.fetchedAt == null || offered.fetchedAt > held.fetchedAt)
  );
}

/**
 * Whether a title's details are to be fetched again: [maxAge] old, of
 * unknown age, for another region, or missing. One dated that far ahead was
 * stamped by a wrong clock, and counts as old.
 */
export function isOutOfDate(
  title: Omit<TitleCopy, "hasPoster">,
  { watchRegion, maxAge, now }: { watchRegion: string; maxAge: number; now: number },
): boolean {
  return (
    !title.hasDetails ||
    title.fetchedAt == null ||
    title.watchRegion !== watchRegion ||
    Math.abs(now - title.fetchedAt) >= maxAge
  );
}
