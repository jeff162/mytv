/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Thin wrapper over the TMDB REST API, and the only code that calls
// `api.themoviedb.org`. It returns `null` rather than throwing on a
// non-OK response, for a caller that answers one request with the error
// (`/api/search`). A refresh of many titles passes `stopWhenFailing`, which
// throws when TMDB would refuse the rest as well.
//
// `tmdbApiKey()` is exposed so route handlers can quickly check
// whether TMDB is configured without re-reading `process.env`
// repeatedly; the routes answer 400 without a key.

import type { MediaType } from "../../src/lib/titleIdentity";
import { TMDB_IMAGE_BASE } from "../../src/lib/posterUrl";

export { TMDB_IMAGE_BASE };
export const TMDB_BASE = "https://api.themoviedb.org/3";
/** How long TMDB may take over one request. */
export const TMDB_REQUEST_TIMEOUT_MS = 8000;
// The most `append_to_response` takes; TMDB refuses the whole request, with
// a 400, when it names more.
const MAX_APPENDED = 20;

export function tmdbApiKey(): string | undefined {
  return process.env.TMDB_API_KEY;
}

export function tmdbWatchRegion(): string {
  return (process.env.TMDB_WATCH_REGION || "US").trim().toUpperCase();
}

// Wrap a TMDB image URL in our local image proxy so the file is
// fetched once and cached on disk.
export function tmdbPosterProxyUrl(
  posterPath: string | null | undefined,
  size: "w92" | "w500" = "w500",
): string | null {
  if (!posterPath) return null;
  const raw = `${TMDB_IMAGE_BASE}/${size}${posterPath}`;
  return `/api/image-proxy?url=${encodeURIComponent(raw)}`;
}

// Every TMDB API request goes through here, which adds the key, so the
// address it logs never carries it: the logs (the desktop app's debug.log,
// the Linux journal) are readable more widely than the settings file that
// holds the key. `pathAndQuery` is the address after TMDB_BASE, without the
// key. Null when no key is set, or on any failure.
async function fetchTmdb<T = any>(pathAndQuery: string): Promise<T | null> {
  try {
    return await requestTmdb<T>(pathAndQuery);
  } catch (e) {
    if (!(e instanceof TmdbFailure && e.status != null)) {
      console.error(`TMDB fetch failed for ${pathAndQuery}:`, e);
    }
    return null;
  }
}

/**
 * TMDB did not answer a request. [status] is its HTTP status when it refused,
 * and [retryAfterMs] how long it asked to be left alone, when it said.
 */
export class TmdbFailure extends Error {
  constructor(
    message: string,
    readonly status?: number,
    readonly retryAfterMs?: number,
  ) {
    super(message);
    this.name = "TmdbFailure";
  }
}

async function requestTmdb<T = any>(pathAndQuery: string): Promise<T | null> {
  const key = tmdbApiKey();
  if (!key) return null;
  const separator = pathAndQuery.includes("?") ? "&" : "?";
  const res = await fetch(
    `${TMDB_BASE}${pathAndQuery}${separator}api_key=${encodeURIComponent(key)}`,
    { signal: AbortSignal.timeout(TMDB_REQUEST_TIMEOUT_MS) },
  );
  if (!res.ok) {
    throw new TmdbFailure(
      `TMDB answered ${res.status}`,
      res.status,
      readRetryAfter(res.headers.get("retry-after")),
    );
  }
  return (await res.json()) as T;
}

// A `Retry-After` header is a number of seconds or a date.
function readRetryAfter(value: string | null): number | undefined {
  if (!value) return undefined;
  const ms = /^\d+$/.test(value) ? Number(value) * 1000 : Date.parse(value) - Date.now();
  return Number.isFinite(ms) ? Math.max(ms, 0) : undefined;
}

// For a refresh of many titles. Null when TMDB answered about this one
// title, as with an id it no longer knows, so the refresh goes on to the
// next. A rate limit, a refused key, TMDB failing or no connection would
// fail every title the same way, so it throws. Flutter's
// `TmdbServiceException.affectsOnlyThisTitle` has the same rule.
async function stopWhenFailing<T = any>(pathAndQuery: string): Promise<T | null> {
  try {
    return await requestTmdb<T>(pathAndQuery);
  } catch (e) {
    const status = e instanceof TmdbFailure ? e.status : undefined;
    if (status != null && status !== 401 && status !== 429 && status < 500) return null;
    if (e instanceof TmdbFailure) throw e;
    throw new TmdbFailure(`TMDB could not be reached: ${e instanceof Error ? e.message : e}`);
  }
}

type TmdbRequest = typeof fetchTmdb;

// A show's details with the providers, and with the episodes of the seasons
// its viewers need. TMDB's details give a season only an episode count, so
// the seasons are appended to the same request.
// - Which seasons are needed depends on the details, so they are picked from
//   the [stored] ones, with the season after the last known in case it was
//   announced since. A season that does not exist is left out of the answer.
// - The answer is checked with the same rule, and seasons it calls for that
//   were not asked for take one more request. A show with nothing stored,
//   one being added, always takes it.
async function requestShowDetails(
  tmdbId: number | string,
  currentSeasons: number[],
  stored: any | null,
  request: TmdbRequest,
): Promise<any | null> {
  const asked = [
    ...new Set([...episodeDateSeasonTargets(stored, currentSeasons), ...seasonAfterLast(stored)]),
  ].slice(0, MAX_APPENDED - 1);
  const response = await request(showPath(tmdbId, ["watch/providers", ...asked.map(seasonKey)]));
  if (!response) return null;

  const details: any = {};
  const episodes = new Map<number, any[]>();
  const readEpisodes = (answer: any, seasons: number[]) => {
    for (const season of seasons) {
      const list = answer?.[seasonKey(season)]?.episodes;
      if (Array.isArray(list)) episodes.set(season, list.map(storedEpisode));
    }
  };
  for (const [key, value] of Object.entries(response)) {
    if (!key.startsWith("season/")) details[key] = value;
  }
  readEpisodes(response, asked);
  if (!Array.isArray(details.seasons)) return details;

  const listed = new Set(details.seasons.map((season: any) => season?.season_number));
  const missing = episodeDateSeasonTargets(details, currentSeasons).filter(
    (season) => listed.has(season) && !asked.includes(season),
  );
  for (let i = 0; i < missing.length; i += MAX_APPENDED) {
    const seasons = missing.slice(i, i + MAX_APPENDED);
    readEpisodes(await request(showPath(tmdbId, seasons.map(seasonKey))), seasons);
  }

  return {
    ...details,
    seasons: details.seasons.map((season: any) =>
      episodes.has(season?.season_number)
        ? { ...season, episodes: episodes.get(season.season_number) }
        : season,
    ),
  };
}

const seasonKey = (season: number) => `season/${season}`;

const showPath = (tmdbId: number | string, appended: string[]) =>
  `/tv/${tmdbId}?language=en-US&append_to_response=${appended.join(",")}`;

// Without the cast and crew, which are most of a season's answer.
const storedEpisode = (episode: any) => ({
  id: episode.id,
  episode_number: episode.episode_number,
  name: episode.name,
  air_date: episode.air_date ?? null,
});

function seasonAfterLast(details: any | null): number[] {
  const numbers = (Array.isArray(details?.seasons) ? details.seasons : [])
    .map((season: any) => season?.season_number)
    .filter((number: unknown) => typeof number === "number");
  return numbers.length > 0 ? [Math.max(...numbers) + 1] : [];
}

// The seasons a show's details carry episode dates for: the one each viewer is
// on and the next, then those airing around now. [currentSeasons] are the
// viewers', each profile that has the show being one.
function episodeDateSeasonTargets(details: any | null, currentSeasons: number[]): number[] {
  const targets = new Set<number>();
  const add = (value: unknown) => {
    const number = typeof value === "number" ? value : Number(value);
    if (Number.isFinite(number) && number > 0) targets.add(number);
  };

  for (const season of currentSeasons) {
    add(season);
    add(season + 1);
  }
  add(details?.last_episode_to_air?.season_number);
  add(details?.next_episode_to_air?.season_number);

  const seasons = Array.isArray(details?.seasons) ? details.seasons : [];
  const now = Date.now();
  const regularSeasons = seasons
    .map((season: any) => ({
      seasonNumber: season.season_number,
      airDate: season.air_date ?? null,
    }))
    .filter((season: any) => typeof season.seasonNumber === "number" && season.seasonNumber > 0);
  const airedSeasons = regularSeasons
    .filter((season: any) => season.airDate && new Date(season.airDate).getTime() <= now)
    .sort((a: any, b: any) => a.seasonNumber - b.seasonNumber);
  add(airedSeasons.at(-1)?.seasonNumber);
  const upcomingSeasons = regularSeasons
    .filter((season: any) => season.airDate && new Date(season.airDate).getTime() > now)
    .sort((a: any, b: any) => a.seasonNumber - b.seasonNumber);
  add(upcomingSeasons[0]?.seasonNumber);

  // Specials have a timeline of their own, so which have aired, and which is
  // newest, needs all their dates (src/lib/utils.ts).
  const hasSpecials = seasons.some((season: any) => season.season_number === 0);
  return [...targets, ...(hasSpecials ? [0] : [])];
}

/**
 * Whether stored [details] list a season they would be fetched with the
 * episodes of and lack them, as when they were fetched for a recommendation,
 * or before a viewer reached that season.
 */
export function lacksEpisodeDates(details: any, currentSeasons: number[]): boolean {
  if (!Array.isArray(details?.seasons)) return false;
  const wanted = new Set(episodeDateSeasonTargets(details, currentSeasons));
  return details.seasons.some(
    (season: any) => wanted.has(season?.season_number) && !Array.isArray(season.episodes),
  );
}

function pickFirstProvider(providers: any[] | undefined): string | null {
  if (!Array.isArray(providers) || providers.length === 0) return null;
  return (
    [...providers].sort(
      (a, b) =>
        (a.display_priority ?? Number.MAX_SAFE_INTEGER) -
        (b.display_priority ?? Number.MAX_SAFE_INTEGER),
    )[0]?.provider_name ?? null
  );
}

export function getSuggestedService(
  details: any,
  watchProviders: any,
  region = tmdbWatchRegion(),
): string | null {
  const regionalProviders = watchProviders?.results?.[region];
  const currentProvider =
    pickFirstProvider(regionalProviders?.flatrate) ??
    pickFirstProvider(regionalProviders?.ads) ??
    pickFirstProvider(regionalProviders?.free);

  if (currentProvider) return currentProvider;

  if (details?.networks?.length) {
    return details.networks[0]?.name ?? null;
  }

  return null;
}

/** [stored] are the details held already, if any (requestShowDetails). */
export async function fetchShowDetailsWithProviders(
  tmdbId: number | string,
  region = tmdbWatchRegion(),
  currentSeasons: number[] = [],
  stored: any | null = null,
  request: TmdbRequest = fetchTmdb,
): Promise<any | null> {
  const response = await requestShowDetails(tmdbId, currentSeasons, stored, request);
  if (!response) return null;
  const { "watch/providers": watchProviders, ...details } = response;

  const regionalProviders = watchProviders?.results?.[region] ?? null;
  const service = getSuggestedService(details, watchProviders, region);

  return {
    ...details,
    service,
    watch_region: region,
    watch_providers: regionalProviders,
  };
}

export async function fetchSeasonDetails(tmdbId: number, season: number): Promise<any | null> {
  return fetchTmdb(`/tv/${tmdbId}/season/${season}?language=en-US`);
}

// TV and movies in one list, as TMDB ranks them. `/search/multi` also
// returns people, which `readSearchSuggestions` drops.
export async function searchTitles(query: string): Promise<any | null> {
  return fetchTmdb(`/search/multi?query=${encodeURIComponent(query)}&language=en-US`);
}

export interface TmdbSearchSuggestion {
  mediaType: MediaType;
  tmdbId: number;
  title: string;
  year: string | null;
  posterUrl: string | null;
}

// The titles in a `/search/multi` response, in TMDB's order. TV and movies
// name their title and first date differently (`name` / `first_air_date`
// against `title` / `release_date`). Flutter's `TmdbService.readSearchResults`
// reads them the same way; `test/fixtures/tmdb-search.json` holds both.
export function readSearchSuggestions(payload: any): TmdbSearchSuggestion[] {
  const results: unknown[] = Array.isArray(payload?.results) ? payload.results : [];
  const suggestions: TmdbSearchSuggestion[] = [];
  for (const result of results) {
    if (!result || typeof result !== "object") continue;
    const r = result as Record<string, any>;
    const mediaType = r.media_type === "tv" || r.media_type === "movie" ? r.media_type : null;
    const tmdbId = typeof r.id === "number" && r.id > 0 ? r.id : null;
    if (!mediaType || tmdbId == null) continue;
    const title = (mediaType === "tv" ? r.name : r.title) || "Unknown";
    const date = mediaType === "tv" ? r.first_air_date : r.release_date;
    suggestions.push({
      mediaType,
      tmdbId,
      title,
      year: typeof date === "string" && date ? date.split("-")[0] : null,
      posterUrl: r.poster_path ? `${TMDB_IMAGE_BASE}/w92${r.poster_path}` : null,
    });
  }
  return suggestions;
}

// A movie's details with its providers, as a show stores them.
export async function fetchMovieDetailsWithProviders(
  tmdbId: number | string,
  region = tmdbWatchRegion(),
  request: TmdbRequest = fetchTmdb,
): Promise<any | null> {
  const response = await request(
    `/movie/${tmdbId}?language=en-US&append_to_response=release_dates,watch/providers`,
  );
  return response ? movieDetailsAsStored(response, region) : null;
}

// A `/movie/:id` response with `release_dates` and `watch/providers`
// appended, as a show stores it:
// - release dates and providers for the watch region only, since other
//   countries' are never read and would bloat stored data;
// - the providers under the keys TV details use (`watch_region`,
//   `watch_providers`), so availability reads one shape;
// - no `service`: a movie's availability is worked out from all its
//   providers each time rather than from one picked service
//   (architecture.md → Titles: TV and movies).
// Flutter's `TmdbService.movieDetailsAsStored` stores the same;
// `test/fixtures/tmdb-movie-details.json` holds both.
export function movieDetailsAsStored(response: any, region: string): any {
  const { "watch/providers": watchProviders, ...details } = response;
  return {
    ...withRegionalReleaseDates(details, region),
    watch_region: region,
    watch_providers: watchProviders?.results?.[region] ?? null,
  };
}

function withRegionalReleaseDates(details: any, region: string): any {
  const results = details.release_dates?.results;
  if (!Array.isArray(results)) return details;
  return {
    ...details,
    release_dates: { results: results.filter((entry: any) => entry?.iso_3166_1 === region) },
  };
}

// A title's details with providers, as a show stores them. [stored] are the
// details held already, if any.
export function fetchTitleDetailsWithProviders(
  mediaType: MediaType,
  tmdbId: number | string,
  stored: any | null = null,
): Promise<any | null> {
  return mediaType === "movie"
    ? fetchMovieDetailsWithProviders(tmdbId)
    : fetchShowDetailsWithProviders(tmdbId, undefined, [], stored);
}

/**
 * A title's details for a refresh, which stops when this throws
 * (`stopWhenFailing`). Null when TMDB does not know the title.
 * [currentSeasons] are its viewers' positions, or null when it is only
 * recommended, whose cards show no episodes. [stored] are the details held
 * already, if any.
 */
export function fetchTitleForRefresh(
  mediaType: MediaType,
  tmdbId: number,
  currentSeasons: number[] | null,
  stored: any | null,
): Promise<any | null> {
  return mediaType === "movie" || currentSeasons === null
    ? fetchRecommendationDetails(mediaType, tmdbId, undefined, stopWhenFailing)
    : fetchShowDetailsWithProviders(tmdbId, undefined, currentSeasons, stored, stopWhenFailing);
}

// A title's details in one request, as a recommendation stores them: a
// movie's as a show stores them, and a show's with its providers but
// without the per-season episode dates a show in the library keeps. The
// providers say which of the profile's sources it can be watched on.
// Flutter's `TmdbService.fetchTitleDetails` stores the same.
export async function fetchRecommendationDetails(
  mediaType: MediaType,
  tmdbId: number | string,
  region = tmdbWatchRegion(),
  request: TmdbRequest = fetchTmdb,
): Promise<any | null> {
  if (mediaType === "movie") return fetchMovieDetailsWithProviders(tmdbId, region, request);
  const response = await request(`/tv/${tmdbId}?language=en-US&append_to_response=watch/providers`);
  if (!response) return null;
  const { "watch/providers": watchProviders, ...details } = response;
  return {
    ...details,
    watch_region: region,
    watch_providers: watchProviders?.results?.[region] ?? null,
  };
}
