/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Thin wrapper over the TMDB REST API.
//
// The four functions below are the only places we hit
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

export const TMDB_BASE = 'https://api.themoviedb.org/3';
export const TMDB_IMAGE_BASE = 'https://image.tmdb.org/t/p';

export function tmdbApiKey(): string | undefined {
  return process.env.TMDB_API_KEY;
}

export function tmdbWatchRegion(): string {
  return (process.env.TMDB_WATCH_REGION || 'US').trim().toUpperCase();
}

// Wrap a TMDB image URL in our local image proxy so the file is
// fetched once and cached on disk.
export function tmdbPosterProxyUrl(posterPath: string | null | undefined, size: 'w92' | 'w500' = 'w500'): string | null {
  if (!posterPath) return null;
  const raw = `${TMDB_IMAGE_BASE}/${size}${posterPath}`;
  return `/api/image-proxy?url=${encodeURIComponent(raw)}`;
}

async function fetchJson<T = any>(url: string): Promise<T | null> {
  try {
    const res = await fetch(url);
    if (!res.ok) return null;
    return await res.json() as T;
  } catch (e) {
    console.error(`TMDB fetch failed for ${url}:`, e);
    return null;
  }
}

export async function fetchShowDetails(tmdbId: number | string): Promise<any | null> {
  const key = tmdbApiKey();
  if (!key) return null;
  return fetchJson(`${TMDB_BASE}/tv/${tmdbId}?api_key=${key}&language=en-US`);
}

export async function fetchWatchProviders(tmdbId: number | string): Promise<any | null> {
  const key = tmdbApiKey();
  if (!key) return null;
  return fetchJson(`${TMDB_BASE}/tv/${tmdbId}/watch/providers?api_key=${key}`);
}

function pickFirstProvider(providers: any[] | undefined): string | null {
  if (!Array.isArray(providers) || providers.length === 0) return null;
  return [...providers]
    .sort((a, b) => (a.display_priority ?? Number.MAX_SAFE_INTEGER) - (b.display_priority ?? Number.MAX_SAFE_INTEGER))[0]
    ?.provider_name ?? null;
}

export function getSuggestedService(details: any, watchProviders: any, region = tmdbWatchRegion()): string | null {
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

export async function fetchShowDetailsWithProviders(tmdbId: number | string, region = tmdbWatchRegion()): Promise<any | null> {
  const [details, watchProviders] = await Promise.all([
    fetchShowDetails(tmdbId),
    fetchWatchProviders(tmdbId),
  ]);

  if (!details) return null;

  const regionalProviders = watchProviders?.results?.[region] ?? null;
  const service = getSuggestedService(details, watchProviders, region);

  return {
    ...details,
    service,
    watch_region: region,
    watch_providers: regionalProviders,
  };
}

export async function fetchSeasonDetails(tmdbId: number | string, season: number | string): Promise<any | null> {
  const key = tmdbApiKey();
  if (!key) return null;
  return fetchJson(`${TMDB_BASE}/tv/${tmdbId}/season/${season}?api_key=${key}&language=en-US`);
}

export async function searchShows(query: string): Promise<any | null> {
  const key = tmdbApiKey();
  if (!key) return null;
  return fetchJson(`${TMDB_BASE}/search/tv?api_key=${key}&query=${encodeURIComponent(query)}&language=en-US`);
}
