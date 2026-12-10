/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Thin wrapper over the TMDB REST API.
//
// The functions below are the only places we hit
// `api.themoviedb.org`. Each route handler that previously did its
// own `fetch(...themoviedb...)` call now goes through here. The
// service deliberately returns `null` (rather than throwing) on
// non-OK responses so callers can choose between "skip this row"
// (`/api/shows/refresh` iterates many) and "surface a 4xx/5xx"
// (`/api/search` returns one).
//
// `tmdbApiKey()` is exposed so route handlers can quickly check
// whether TMDB is configured without re-reading `process.env`
// repeatedly. The unconfigured path falls back to the Gemini AI in
// `/api/search`; the other routes 400 out.

import type { MediaType } from "../../src/lib/titleIdentity";
import { TMDB_IMAGE_BASE } from "../../src/lib/posterUrl";

export { TMDB_IMAGE_BASE };
export const TMDB_BASE = "https://api.themoviedb.org/3";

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
  const key = tmdbApiKey();
  if (!key) return null;
  const separator = pathAndQuery.includes("?") ? "&" : "?";
  try {
    const res = await fetch(
      `${TMDB_BASE}${pathAndQuery}${separator}api_key=${encodeURIComponent(key)}`,
    );
    if (!res.ok) return null;
    return (await res.json()) as T;
  } catch (e) {
    console.error(`TMDB fetch failed for ${pathAndQuery}:`, e);
    return null;
  }
}

// Just the `/tv/:id` response, one request, without providers or the
// per-season episode dates `fetchShowDetailsWithProviders` adds. Enough
// for Update Progress's season list.
export async function fetchBasicShowDetails(tmdbId: number): Promise<any | null> {
  return fetchTmdb(`/tv/${tmdbId}?language=en-US`);
}

async function enrichShowDetailsWithEpisodeDates(
  details: any | null,
  currentSeason?: number | null,
): Promise<any | null> {
  if (!details || !Array.isArray(details.seasons)) return details;

  const seasonNumbers = episodeDateSeasonTargets(details, currentSeason);
  if (seasonNumbers.length === 0) return details;

  const seasonDetails = await Promise.all(
    seasonNumbers.map(async (seasonNumber) => ({
      seasonNumber,
      details: await fetchSeasonDetails(details.id, seasonNumber),
    })),
  );
  const episodesBySeason = new Map<number, any[]>();
  for (const entry of seasonDetails) {
    if (Array.isArray(entry.details?.episodes)) {
      episodesBySeason.set(entry.seasonNumber, entry.details.episodes);
    }
  }
  if (episodesBySeason.size === 0) return details;

  return {
    ...details,
    seasons: details.seasons.map((season: any) => {
      const seasonNumber = season.season_number ?? season.seasonNumber;
      const episodes = episodesBySeason.get(seasonNumber);
      if (!episodes) return season;
      return {
        ...season,
        episodes: episodes.map((episode: any) => ({
          id: episode.id,
          episode_number: episode.episode_number,
          name: episode.name,
          air_date: episode.air_date ?? null,
        })),
      };
    }),
  };
}

function episodeDateSeasonTargets(details: any, currentSeason?: number | null): number[] {
  const targets = new Set<number>();
  const add = (value: unknown) => {
    const number = typeof value === "number" ? value : Number(value);
    if (Number.isFinite(number) && number > 0) targets.add(number);
  };

  add(currentSeason);
  if (currentSeason != null) add(currentSeason + 1);
  add(details.last_episode_to_air?.season_number);
  add(details.next_episode_to_air?.season_number);

  const seasons = Array.isArray(details.seasons) ? details.seasons : [];
  const now = Date.now();
  const regularSeasons = seasons
    .map((season: any) => ({
      seasonNumber: season.season_number ?? season.seasonNumber,
      airDate: season.air_date ?? season.airDate ?? null,
      episodeCount: season.episode_count ?? season.episodeCount ?? 0,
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
  // newest, needs all their dates (src/lib/utils.ts). One more request, which
  // takes no regular season's place.
  const hasSpecials = seasons.some(
    (season: any) => (season.season_number ?? season.seasonNumber) === 0,
  );
  return [...[...targets].slice(0, 4), ...(hasSpecials ? [0] : [])];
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

export async function fetchShowDetailsWithProviders(
  tmdbId: number | string,
  region = tmdbWatchRegion(),
  currentSeason?: number | null,
): Promise<any | null> {
  // Providers come appended to the details: one request, not two.
  const response = await fetchTmdb(
    `/tv/${tmdbId}?language=en-US&append_to_response=watch/providers`,
  );
  if (!response) return null;
  const { "watch/providers": watchProviders, ...details } = response;
  const enrichedDetails = await enrichShowDetailsWithEpisodeDates(details, currentSeason);

  const regionalProviders = watchProviders?.results?.[region] ?? null;
  const service = getSuggestedService(enrichedDetails, watchProviders, region);

  return {
    ...enrichedDetails,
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
): Promise<any | null> {
  const response = await fetchTmdb(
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

// A title's details with providers, as a show stores them.
export function fetchTitleDetailsWithProviders(
  mediaType: MediaType,
  tmdbId: number | string,
  currentSeason?: number | null,
): Promise<any | null> {
  return mediaType === "movie"
    ? fetchMovieDetailsWithProviders(tmdbId)
    : fetchShowDetailsWithProviders(tmdbId, undefined, currentSeason);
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
): Promise<any | null> {
  if (mediaType === "movie") return fetchMovieDetailsWithProviders(tmdbId, region);
  const response = await fetchTmdb(
    `/tv/${tmdbId}?language=en-US&append_to_response=watch/providers`,
  );
  if (!response) return null;
  const { "watch/providers": watchProviders, ...details } = response;
  return {
    ...details,
    watch_region: region,
    watch_providers: watchProviders?.results?.[region] ?? null,
  };
}
