/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Reading the TMDB details a `titles` row stores. Pure, so the migration
// that fills the table and the running server (server/titles.ts) share it.

export type TitleDetails = Record<string, any>;

/** Details as an object, from JSON text or a payload; null when they are neither. */
export function parseTitleDetails(value: unknown): TitleDetails | null {
  let details = value;
  if (typeof value === "string") {
    try {
      details = JSON.parse(value);
    } catch {
      return null;
    }
  }
  return details && typeof details === "object" && !Array.isArray(details)
    ? (details as TitleDetails)
    : null;
}

/** The columns of a `titles` row that its details decide. */
export function titleFieldsFromDetails(details: TitleDetails) {
  const name = details.name ?? details.title;
  return {
    title: typeof name === "string" && name.trim() ? name.trim() : null,
    nextEpisodeReleaseDate: text(details.next_episode_to_air?.air_date),
    lastAiredDate: text(details.last_episode_to_air?.air_date),
    totalSeasons: count(details.number_of_seasons),
    totalEpisodes: count(details.number_of_episodes),
    watchRegion: text(details.watch_region),
  };
}

/**
 * [details] with the episodes [other] has for any season [details] lists
 * without them. Episode dates are fetched only for the seasons around one
 * viewer's position, so each copy of a title may hold seasons the other
 * lacks, and other profiles may be on those.
 */
export function withEpisodesFrom(details: TitleDetails, other: TitleDetails | null): TitleDetails {
  if (!Array.isArray(details.seasons) || !Array.isArray(other?.seasons)) return details;
  const episodes = new Map<unknown, unknown[]>();
  for (const season of other.seasons) {
    if (Array.isArray(season?.episodes)) episodes.set(season.season_number, season.episodes);
  }
  return {
    ...details,
    seasons: details.seasons.map((season: any) =>
      season && !Array.isArray(season.episodes) && episodes.has(season.season_number)
        ? { ...season, episodes: episodes.get(season.season_number) }
        : season,
    ),
  };
}

function text(value: unknown): string | null {
  return typeof value === "string" && value ? value : null;
}

function count(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) ? value : null;
}
