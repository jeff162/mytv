/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Movie availability ---
// Where a movie not yet watched is listed on Watch Now's Movies view, and
// what its card's availability line says. Flutter's `movie_availability.dart`
// mirrors these rules, and test/fixtures/movie-availability.json holds both
// to the same results, so change them together.
//
// A movie's availability is worked out from all of TMDB's providers each
// time (JustWatch data, the watch region's only), never stored as a picked
// service, because its value is answering "can I watch this now" as the
// providers change (architecture.md → Titles: TV and movies).
//
// - Available: an included, free or ad-supported provider is one of the
//   profile's sources that is on. Providers match sources as a show's
//   service suggestions do (`suggestServices`): by name, or an OTA source
//   by network name.
// - Elsewhere: released, but not on a source that is on. The line names
//   the easiest way to watch, in order: a source of yours that is paused,
//   free (or with ads) on any service, rent, a subscription service that is
//   not one of the sources, buy, or not streaming at all. Free comes first
//   because it costs nothing to add, and rent before a subscription because
//   renting one movie is more likely than signing up for a service. Rent
//   and buy name a store that is one of the sources first (a store the
//   user has an account with, connected by making it an alias, such as
//   "Apple TV Store" as the same as "Apple TV"), else TMDB's first.
// - Coming: not released yet. Any provider at all means released, whatever
//   the dates say. Without one, the digital release date (TMDB release type
//   4) decides; a movie with no digital date is coming while its theatrical
//   release is ahead or within COMING_AFTER_THEATRICAL_DAYS, because a movie
//   in cinemas has not reached streaming yet, and otherwise it is not
//   streaming. The theatrical date is the region's (types 2 and 3), else
//   TMDB's primary release date.

import {
  byDisplayPriority,
  getAliasRootSource,
  getDisplaySourceName,
  getEffectiveActive,
} from "./sourceGraph";
import { isMovie } from "./titleIdentity";
import { compareLibraryNames } from "./libraryGroups";
import type { Show, Source, TmdbShowData, TmdbWatchProvider } from "./types";
import { parseTmdbData } from "./utils";

export type MovieSection = "available" | "elsewhere" | "coming";

export type MovieAvailabilityLine =
  // On one of the profile's sources that is on, by its display name.
  | { kind: "on"; name: string }
  // On one of the profile's sources that is paused.
  | { kind: "paused"; name: string }
  // Free or with ads on a service that is not one of the sources.
  | { kind: "free"; name: string }
  // Needs a subscription to a service that is not one of the sources.
  | { kind: "streaming"; name: string }
  | { kind: "rent"; name: string }
  | { kind: "buy"; name: string }
  | { kind: "notStreaming" }
  | { kind: "coming"; date: string | null; dateKind: "digital" | "theatrical" | null };

export interface MovieAvailability {
  section: MovieSection;
  line: MovieAvailabilityLine;
}

export type MovieProviderKind = "flatrate" | "free" | "ads" | "rent" | "buy";

// The provider kinds in the order the provider list shows them.
export const MOVIE_PROVIDER_KINDS: MovieProviderKind[] = ["flatrate", "free", "ads", "rent", "buy"];

const INCLUDED_KINDS: MovieProviderKind[] = ["flatrate", "free", "ads"];

export const COMING_AFTER_THEATRICAL_DAYS = 183;

// How long a movie that has just become available carries the NEW strip.
export const NEW_AVAILABLE_MS = 7 * 24 * 60 * 60 * 1000;

const DIGITAL_RELEASE = 4;
const THEATRICAL_RELEASES = new Set([2, 3]);
const DATE_PREFIX = /^(\d{4}-\d{2}-\d{2})/;

function providerNames(providers: TmdbWatchProvider[] | undefined): string[] {
  return byDisplayPriority(providers)
    .map((name) => (typeof name === "string" ? name.trim() : ""))
    .filter((name) => name.length > 0);
}

// The profile's source a provider is, if any: by name, or an OTA source by
// network name, as `suggestServices` matches.
function sourceForProvider(name: string, sources: Source[]): Source | null {
  const key = name.toLowerCase();
  const sorted = [...sources].sort((a, b) =>
    a.name.toLowerCase().localeCompare(b.name.toLowerCase()),
  );
  return (
    sorted.find(
      (source) =>
        source.name.trim().toLowerCase() === key ||
        (source.type === "ota" && (source.networkName ?? "").trim().toLowerCase() === key),
    ) ?? null
  );
}

export interface MovieProvider {
  name: string;
  // The matching source's display name and whether it is on, when the
  // provider is one of the profile's sources.
  source: { name: string; active: boolean } | null;
}

// Every provider by kind, for the Where to watch list (a movie's, or a
// recommended show's). Kinds with none are left out.
export function movieProviders(
  tmdbData: Show["tmdbData"] | TmdbShowData | null | undefined,
  sources: Source[],
): Array<{ kind: MovieProviderKind; providers: MovieProvider[] }> {
  const providers = parseTmdbData(tmdbData)?.watch_providers;
  return MOVIE_PROVIDER_KINDS.map((kind) => ({
    kind,
    providers: providerNames(providers?.[kind]).map((name) => {
      const source = sourceForProvider(name, sources);
      return {
        name,
        source: source
          ? {
              name: getDisplaySourceName(source.name, sources),
              active: getEffectiveActive(source, sources),
            }
          : null,
      };
    }),
  })).filter((group) => group.providers.length > 0);
}

export interface WatchedOnSuggestions {
  // The profile's sources the movie is on, each named by its alias root:
  // first those that are on with it included (subscription, free or with
  // ads), then the rest (a paused source, a store to rent or buy from that
  // is a source), each group in the provider list's order.
  matches: string[];
  // The field's starting value: the source it is included on, when there
  // is exactly one, since that is where it was almost certainly watched.
  prefill: string | null;
}

// Where a watched movie may have been watched, for the archive dialog's
// "Watched on" field. Once watched, the place is recorded as the movie's
// service, because availability no longer matters and where it was
// watched does not change (architecture.md → Titles: TV and movies).
export function watchedOnSuggestions(
  tmdbData: Show["tmdbData"] | TmdbShowData | null | undefined,
  sources: Source[],
): WatchedOnSuggestions {
  const providers = parseTmdbData(tmdbData)?.watch_providers;
  const included: string[] = [];
  const others: string[] = [];
  const seen = new Set<string>();
  for (const kind of MOVIE_PROVIDER_KINDS) {
    for (const name of providerNames(providers?.[kind])) {
      const source = sourceForProvider(name, sources);
      if (!source) continue;
      const root = getAliasRootSource(source, sources);
      if (seen.has(root.id)) continue;
      seen.add(root.id);
      const isIncluded = INCLUDED_KINDS.includes(kind) && getEffectiveActive(source, sources);
      (isIncluded ? included : others).push(root.name);
    }
  }
  return { matches: [...included, ...others], prefill: included.length === 1 ? included[0] : null };
}

function earliestDate(dates: Array<string | undefined>): string | null {
  const days = dates
    .map((value) => (typeof value === "string" ? DATE_PREFIX.exec(value)?.[1] : undefined))
    .filter((day): day is string => !!day)
    .sort();
  return days[0] ?? null;
}

function releaseDates(data: TmdbShowData | null) {
  const entries = (data?.release_dates?.results ?? []).flatMap(
    (result) => result?.release_dates ?? [],
  );
  return {
    digital: earliestDate(
      entries.filter((entry) => entry?.type === DIGITAL_RELEASE).map((e) => e.release_date),
    ),
    theatrical:
      earliestDate(
        entries
          .filter((entry) => THEATRICAL_RELEASES.has(entry?.type ?? -1))
          .map((e) => e.release_date),
      ) ?? earliestDate([data?.release_date]),
  };
}

// The calendar date `days` before a "YYYY-MM-DD" date.
function calendarDaysBefore(day: string, days: number): string {
  const [year, month, date] = day.split("-").map(Number);
  return new Date(Date.UTC(year, month - 1, date - days)).toISOString().slice(0, 10);
}

// The store to name for rent or buy: the first that is one of the sources,
// by its display name, else TMDB's first. Whether the source is on does not
// matter, because a store account is not paused like a subscription.
function preferredStore(
  providers: TmdbWatchProvider[] | undefined,
  sources: Source[],
): string | null {
  const names = providerNames(providers);
  for (const name of names) {
    const source = sourceForProvider(name, sources);
    if (source) return getDisplaySourceName(source.name, sources);
  }
  return names[0] ?? null;
}

// `today` is the local calendar date ("YYYY-MM-DD", `todayCalendarDate`).
export function movieAvailability(
  tmdbData: Show["tmdbData"] | TmdbShowData | null | undefined,
  sources: Source[],
  today: string,
): MovieAvailability {
  const data = parseTmdbData(tmdbData);
  const providers = data?.watch_providers;

  let paused: string | null = null;
  let free: string | null = null;
  let streaming: string | null = null;
  for (const kind of INCLUDED_KINDS) {
    for (const name of providerNames(providers?.[kind])) {
      const source = sourceForProvider(name, sources);
      if (!source) {
        if (kind === "flatrate") streaming ??= name;
        else free ??= name;
        continue;
      }
      const display = getDisplaySourceName(source.name, sources);
      if (getEffectiveActive(source, sources)) {
        return { section: "available", line: { kind: "on", name: display } };
      }
      paused ??= display;
    }
  }
  if (paused) return { section: "elsewhere", line: { kind: "paused", name: paused } };
  if (free) return { section: "elsewhere", line: { kind: "free", name: free } };
  const rent = preferredStore(providers?.rent, sources);
  if (rent) return { section: "elsewhere", line: { kind: "rent", name: rent } };
  if (streaming) return { section: "elsewhere", line: { kind: "streaming", name: streaming } };
  const buy = preferredStore(providers?.buy, sources);
  if (buy) return { section: "elsewhere", line: { kind: "buy", name: buy } };

  const { digital, theatrical } = releaseDates(data);
  if (digital) {
    return digital > today
      ? { section: "coming", line: { kind: "coming", date: digital, dateKind: "digital" } }
      : { section: "elsewhere", line: { kind: "notStreaming" } };
  }
  if (!theatrical) {
    return { section: "coming", line: { kind: "coming", date: null, dateKind: null } };
  }
  if (theatrical >= calendarDaysBefore(today, COMING_AFTER_THEATRICAL_DAYS)) {
    return {
      section: "coming",
      line: { kind: "coming", date: theatrical, dateKind: "theatrical" },
    };
  }
  return { section: "elsewhere", line: { kind: "notStreaming" } };
}

// When a refresh found the movie available, for its NEW strip: kept while
// it stays available, the refresh time when it has just become available,
// and cleared when it is not. Both refreshes compare the stored and new
// TMDB data against the same, current sources, so turning a source on
// never marks a movie new: NEW means newly streaming. A movie added while
// already available has nothing to compare against and gets no strip.
export function availableSinceAfterRefresh({
  previousTmdbData,
  nextTmdbData,
  availableSince,
  sources,
  now,
  today,
}: {
  previousTmdbData: Show["tmdbData"] | TmdbShowData | null | undefined;
  nextTmdbData: Show["tmdbData"] | TmdbShowData | null | undefined;
  availableSince: number | null | undefined;
  sources: Source[];
  now: number;
  today: string;
}): number | null {
  if (movieAvailability(nextTmdbData, sources, today).section !== "available") return null;
  if (availableSince != null) return availableSince;
  if (!previousTmdbData) return null;
  return movieAvailability(previousTmdbData, sources, today).section === "available" ? null : now;
}

export function isNewlyAvailable(show: Pick<Show, "availableSince">, now: number): boolean {
  return show.availableSince != null && now - show.availableSince < NEW_AVAILABLE_MS;
}

export interface MovieListing<T> {
  movie: T;
  availability: MovieAvailability;
}

function addedTime(show: Pick<Show, "createdAt">) {
  return show.createdAt ?? 0;
}

// Watch Now's Movies view: every movie not archived, by section.
// Available and Elsewhere list the most recently added first, ties by
// title (Flutter's sort is not stable, so input order cannot decide). Coming lists
// the soonest date first (a past theatrical date, in cinemas now, before
// any future one) and undated movies last, ties by title.
export function watchNowMovieSections<T extends Show>(
  shows: T[],
  sources: Source[],
  today: string,
) {
  const listed = shows
    .filter((show) => isMovie(show) && !show.isArchived)
    .map((movie) => ({ movie, availability: movieAvailability(movie.tmdbData, sources, today) }));
  const byAdded = (a: MovieListing<T>, b: MovieListing<T>) =>
    addedTime(b.movie) - addedTime(a.movie) || compareLibraryNames(a.movie.title, b.movie.title);
  const comingDate = (listing: MovieListing<T>) =>
    listing.availability.line.kind === "coming" ? listing.availability.line.date : null;
  return {
    available: listed.filter((l) => l.availability.section === "available").sort(byAdded),
    elsewhere: listed.filter((l) => l.availability.section === "elsewhere").sort(byAdded),
    coming: listed
      .filter((l) => l.availability.section === "coming")
      .sort((a, b) => {
        const dateA = comingDate(a);
        const dateB = comingDate(b);
        if (dateA !== dateB) {
          if (dateA === null) return 1;
          if (dateB === null) return -1;
          return dateA < dateB ? -1 : 1;
        }
        return compareLibraryNames(a.movie.title, b.movie.title);
      }),
  };
}
