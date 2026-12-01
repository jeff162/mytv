/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Page filter ---
// One filter, set from the page header, that narrows Watch Now, the Library
// and Recs (see _Page filter_ in docs/architecture.md). Choices within a group widen
// the list (Sid or Alex); groups narrow each other (Sid and liked). A group
// that does not apply to a page is ignored there but keeps its setting.
// Flutter has the same rules (`page_filter.dart`), held to the same results
// by test/fixtures/page-filter.json, so change them together.

import type { RecommenderParentKind } from "./recommenders";
import { readMediaType, type MediaType } from "./titleIdentity";

// The Library is two pages to the filter: All, Want to Watch, Archive and any
// search ("library"), which hold movies too and so also read the Type group,
// and Watching and Suspended ("libraryShows"), which hold only shows.
export type FilterPage = "watchNow" | "library" | "libraryShows" | "recs";

export type RatingChoice = "liked" | "ok" | "notForMe" | "unrated";

/** The Rating group's choices, in the order the sheet lists them. */
export const RATING_CHOICES: RatingChoice[] = ["liked", "ok", "notForMe", "unrated"];

export interface PageFilter {
  /** Recommender keys (see `recommenderKey`). */
  recommendedBy: string[];
  ratings: RatingChoice[];
  suggestToOthers: boolean;
  /** The Type group: TV or movies only, or null for both. */
  mediaType: MediaType | null;
}

export const EMPTY_PAGE_FILTER: PageFilter = {
  recommendedBy: [],
  ratings: [],
  suggestToOthers: false,
  mediaType: null,
};

/**
 * The groups each page reads. Recommendations have no rating or suggest
 * flag. Type applies only where both kinds are listed: Watch Now has its
 * own Movies tab, and Library Watching and Suspended hold only shows.
 */
export function pageFilterGroups(page: FilterPage) {
  return {
    recommendedBy: true,
    rating: page !== "recs",
    suggestToOthers: page !== "recs",
    mediaType: page === "library" || page === "recs",
  };
}

/** The filter with the groups `page` reads cleared; the others keep their setting. */
export function clearedOn(filter: PageFilter, page: FilterPage): PageFilter {
  const groups = pageFilterGroups(page);
  return {
    recommendedBy: [],
    ratings: groups.rating ? [] : filter.ratings,
    suggestToOthers: groups.suggestToOthers ? false : filter.suggestToOthers,
    mediaType: groups.mediaType ? null : filter.mediaType,
  };
}

interface RecommenderLike {
  parentKind: RecommenderParentKind;
  parentId: string;
  contactId: string | null;
  name: string;
  createdAt: number;
}

/**
 * Who a recommender row names: the friend when it has one, else the name
 * ignoring case and surrounding spaces, so a name never added as a friend
 * can still be picked.
 */
export function recommenderKey(row: { contactId: string | null; name: string }): string {
  return row.contactId ? `contact:${row.contactId}` : `name:${row.name.trim().toLowerCase()}`;
}

export interface RecommenderChoice {
  key: string;
  name: string;
  isFriend: boolean;
}

/**
 * The people the Recommended by group offers: everyone who recommended
 * something in the profile, so no choice matches nothing. A name kept as
 * text shows as first written. Alphabetical, a friend before a text name
 * of the same name.
 */
export function recommenderChoices(rows: RecommenderLike[]): RecommenderChoice[] {
  const byKey = new Map<string, RecommenderLike>();
  for (const row of rows) {
    const key = recommenderKey(row);
    const seen = byKey.get(key);
    if (!seen || row.createdAt < seen.createdAt) byKey.set(key, row);
  }
  return [...byKey.entries()]
    .map(([key, row]) => ({ key, name: row.name.trim(), isFriend: !!row.contactId }))
    .sort((a, b) => {
      const byName = a.name.localeCompare(b.name, undefined, { sensitivity: "base" });
      if (byName !== 0) return byName;
      if (a.isFriend !== b.isFriend) return a.isFriend ? -1 : 1;
      return a.key < b.key ? -1 : a.key > b.key ? 1 : 0;
    });
}

/**
 * The part of the filter that applies on `page`: groups the page does not
 * read are dropped, and so are people no longer among the choices (a
 * friend deleted, a show removed), so a filter cannot be stuck on a person
 * the sheet no longer lists.
 */
export function effectivePageFilter(
  filter: PageFilter,
  page: FilterPage,
  rows: RecommenderLike[],
): PageFilter {
  const groups = pageFilterGroups(page);
  const known = new Set(recommenderChoices(rows).map((choice) => choice.key));
  return {
    recommendedBy: filter.recommendedBy.filter((key) => known.has(key)),
    ratings: groups.rating ? filter.ratings : [],
    suggestToOthers: groups.suggestToOthers && filter.suggestToOthers,
    mediaType: groups.mediaType ? filter.mediaType : null,
  };
}

export function isPageFilterOn(filter: PageFilter): boolean {
  return (
    filter.recommendedBy.length > 0 ||
    filter.ratings.length > 0 ||
    filter.suggestToOthers ||
    filter.mediaType !== null
  );
}

export function ratingChoice(rating: number | null | undefined): RatingChoice | null {
  switch (rating) {
    case 3:
      return "liked";
    case 2:
      return "ok";
    case 1:
      return "notForMe";
    case 0:
    case null:
    case undefined:
      return "unrated";
    default:
      return null;
  }
}

function keysByParent(rows: RecommenderLike[], parentKind: RecommenderParentKind) {
  const map = new Map<string, Set<string>>();
  for (const row of rows) {
    if (row.parentKind !== parentKind) continue;
    const keys = map.get(row.parentId) ?? new Set<string>();
    keys.add(recommenderKey(row));
    map.set(row.parentId, keys);
  }
  return map;
}

function matchesRecommendedBy(filter: PageFilter, keys: Set<string> | undefined) {
  return (
    filter.recommendedBy.length === 0 || filter.recommendedBy.some((key) => keys?.has(key) ?? false)
  );
}

// A title without a media type is TV (architecture.md → Titles: TV and movies).
function matchesMediaType(filter: PageFilter, mediaType: MediaType | null | undefined) {
  return filter.mediaType === null || filter.mediaType === (mediaType ?? "tv");
}

/** The shows that match the filter on Watch Now or the Library, in the order given. */
export function filterShows<
  T extends {
    id: string;
    mediaType?: MediaType | null;
    rating?: number | null;
    suggestToOthers?: number | boolean | null;
  },
>(shows: T[], rows: RecommenderLike[], filter: PageFilter, page: Exclude<FilterPage, "recs">): T[] {
  const active = effectivePageFilter(filter, page, rows);
  if (!isPageFilterOn(active)) return shows;
  const keys = keysByParent(rows, "show");
  return shows.filter((show) => {
    if (!matchesRecommendedBy(active, keys.get(show.id))) return false;
    if (!matchesMediaType(active, show.mediaType)) return false;
    if (active.ratings.length > 0) {
      const choice = ratingChoice(show.rating);
      if (!choice || !active.ratings.includes(choice)) return false;
    }
    return !active.suggestToOthers || !!show.suggestToOthers;
  });
}

/** The recommendations that match the filter on Recs, in the order given. */
export function filterRecommendations<T extends { id: string; mediaType?: MediaType | null }>(
  recommendations: T[],
  rows: RecommenderLike[],
  filter: PageFilter,
): T[] {
  const active = effectivePageFilter(filter, "recs", rows);
  if (!isPageFilterOn(active)) return recommendations;
  const keys = keysByParent(rows, "recommendation");
  return recommendations.filter(
    (rec) =>
      matchesRecommendedBy(active, keys.get(rec.id)) && matchesMediaType(active, rec.mediaType),
  );
}

/**
 * A filter read back from storage, keeping only what is well formed, so a
 * value written by another version cannot break the pages.
 */
export function parsePageFilter(raw: string | null): PageFilter {
  if (!raw) return EMPTY_PAGE_FILTER;
  try {
    const value = JSON.parse(raw) as Partial<Record<keyof PageFilter, unknown>>;
    return {
      recommendedBy: Array.isArray(value.recommendedBy)
        ? value.recommendedBy.filter((key): key is string => typeof key === "string")
        : [],
      ratings: Array.isArray(value.ratings)
        ? RATING_CHOICES.filter((choice) => (value.ratings as unknown[]).includes(choice))
        : [],
      suggestToOthers: value.suggestToOthers === true,
      // readMediaType reads a missing value as TV; here missing is both.
      mediaType: value.mediaType == null ? null : readMediaType(value.mediaType),
    };
  } catch {
    return EMPTY_PAGE_FILTER;
  }
}
