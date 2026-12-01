/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Search, sort and letters ---
// What narrows, orders and jumps through the Watch Now and Library lists
// (_Search and sort_ in docs/ui-patterns.md). Flutter's `list_controls.dart`
// is the same, and `test/fixtures/list-controls.json` holds both to it.
// - Search: every word typed is somewhere in the title, ignoring case and
//   accents.
// - Sort: each list has its own choices, the first being its usual order.
//   "standard" is a list in groups, which the page builds; every other
//   choice is one list. A title without the value sorted by goes last, and
//   ties go by title, then id, so both clients order alike.
// - Letters: A to Z by the title's first character, or # for anything else.

import { compareLibraryNames } from "./libraryGroups";
import { getDisplaySourceName } from "./sourceGraph";
import { isMovie } from "./titleIdentity";
import type { Show, Source } from "./types";
import { getUnwatchedCount, hasAiredSeasonData } from "./utils";

export type ListSort =
  | "standard"
  | "title"
  | "lastWatched"
  | "recentlyAired"
  | "episodesLeft"
  | "recentlyAdded"
  | "service";

export type SortList =
  "watchNow" | "caughtUp" | "all" | "wantToWatch" | "watching" | "suspended" | "archive";

export const SORT_CHOICES: Record<SortList, ListSort[]> = {
  watchNow: ["lastWatched", "recentlyAired", "title", "episodesLeft"],
  caughtUp: ["standard", "title", "lastWatched"],
  all: ["title", "recentlyAdded", "lastWatched", "service"],
  wantToWatch: ["title", "recentlyAdded", "service"],
  watching: ["title", "lastWatched", "recentlyAdded", "service"],
  suspended: ["standard", "title", "recentlyAdded"],
  archive: ["standard", "title", "lastWatched", "recentlyAdded"],
};

export function sortLabel(sort: ListSort, list: SortList): string {
  switch (sort) {
    case "standard":
      if (list === "caughtUp") return "By next episode";
      return list === "suspended" ? "By service" : "By outcome";
    case "title":
      return "Title";
    case "lastWatched":
      return "Last watched";
    case "recentlyAired":
      return "Recently aired";
    case "episodesLeft":
      return "Fewest left";
    case "recentlyAdded":
      return "Recently added";
    case "service":
      return "Service";
  }
}

export function parseSort(list: SortList, stored: string | null): ListSort {
  return SORT_CHOICES[list].find((choice) => choice === stored) ?? SORT_CHOICES[list][0];
}

// Letters that do not decompose into a plain letter and an accent.
const UNDECOMPOSED: Record<string, string> = { ø: "o", ł: "l", đ: "d", ħ: "h", ı: "i", ŧ: "t" };

export function foldTitle(text: string): string {
  return text
    .toLowerCase()
    .normalize("NFD")
    .replace(/\p{M}/gu, "")
    .replace(/[øłđħıŧ]/g, (letter) => UNDECOMPOSED[letter]);
}

export function matchesSearch(title: string, search: string): boolean {
  const folded = foldTitle(title);
  return foldTitle(search)
    .split(/\s+/)
    .every((word) => folded.includes(word));
}

export function sortTitles<T extends Show>(shows: T[], sort: ListSort, sources: Source[]): T[] {
  const newest = (value: (show: T) => number | null | undefined) => (a: T, b: T) =>
    (value(b) ?? 0) - (value(a) ?? 0);
  const left = (show: T) =>
    hasAiredSeasonData(show) ? (getUnwatchedCount(show) ?? Infinity) : Infinity;
  // An unwatched movie's service is where it was watched before it was
  // unarchived, not where it can be watched.
  const service = (show: T) =>
    isMovie(show) && !show.isArchived ? "" : getDisplaySourceName(show.service, sources);
  const aired = (show: T) => show.lastAiredDate ?? "";
  const compare: Record<ListSort, (a: T, b: T) => number> = {
    standard: () => 0,
    title: () => 0,
    lastWatched: newest((show) => show.lastWatchedAt),
    recentlyAdded: newest((show) => show.createdAt),
    recentlyAired: (a, b) => (aired(a) === aired(b) ? 0 : aired(a) < aired(b) ? 1 : -1),
    episodesLeft: (a, b) => (left(a) === left(b) ? 0 : left(a) - left(b)),
    service: (a, b) => {
      const [nameA, nameB] = [service(a), service(b)];
      if (!nameA || !nameB) return Number(!nameA) - Number(!nameB);
      return compareLibraryNames(nameA, nameB);
    },
  };
  return [...shows].sort(
    (a, b) =>
      compare[sort](a, b) ||
      compareLibraryNames(a.title, b.title) ||
      (a.id < b.id ? -1 : a.id > b.id ? 1 : 0),
  );
}

export function titleLetter(title: string): string {
  const first = foldTitle(title.trim()).charAt(0);
  return first >= "a" && first <= "z" ? first.toUpperCase() : "#";
}

// A list shorter than this scrolls through quickly enough without a strip.
export const LETTER_STRIP_MIN_TITLES = 20;

// The letters a title-sorted list has, each with its first title's id.
export function letterTargets(shows: Array<{ id: string; title: string }>) {
  const targets: Array<{ letter: string; id: string }> = [];
  if (shows.length < LETTER_STRIP_MIN_TITLES) return targets;
  for (const { id, title } of shows) {
    const letter = titleLetter(title);
    if (!targets.some((target) => target.letter === letter)) targets.push({ letter, id });
  }
  return targets;
}
