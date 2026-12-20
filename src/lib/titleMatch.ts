/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Find on TMDB: giving a title entered by hand the TMDB title it is
// (_Find on TMDB_ in docs/architecture.md). Flutter's `title_match.dart` is
// the same, and test/fixtures/title-match.json holds both to it.
//
// - What TMDB knows is taken from it: the id, name, poster and details. What
//   the user said stays: position, status, rating, notes and recommenders.
// - The newest thing to have aired is recorded as seen, as Add Title does.
//   Otherwise everything that aired before the match would count as new: old
//   specials, and episodes of a show archived long ago.

import type { SearchResult, Show, ShowUpdate } from "./types";
import { getNewestEpisode, parseTmdbData, storedSeasonEpisodes } from "./utils";

/** The edit that makes [show] the title [result] is. */
export function matchedShowUpdate(show: Show, result: SearchResult): ShowUpdate {
  const update: ShowUpdate = {
    tmdbId: result.tmdbId ?? null,
    title: result.title,
    posterUrl: result.posterUrl || null,
    nextEpisodeReleaseDate: result.nextEpisodeReleaseDate ?? null,
    lastAiredDate: result.lastAiredDate ?? null,
    totalSeasons: result.totalSeasons ?? null,
    totalEpisodes: result.totalEpisodes ?? null,
    tmdbData: result.tmdbData ?? null,
  };
  if (result.mediaType === "movie") return update;
  const newest = getNewestEpisode({ ...show, ...update });
  return newest
    ? { ...update, lastAcknowledgedEpisode: `S${newest.season}E${newest.episode}` }
    : update;
}

/**
 * Whether TMDB lists the episode [show] is at, or its season when none is
 * watched. Numbers kept by hand may follow another count of the seasons.
 */
export function isPositionListed(show: Show): boolean {
  const number = show.currentSeason ?? 1;
  const season = parseTmdbData(show.tmdbData)?.seasons?.find((s) => s.season_number === number);
  if (!season) return false;
  const episodes = storedSeasonEpisodes(show.tmdbData, number);
  const last = Math.max(
    season.episode_count ?? 0,
    ...(episodes ?? []).map((episode) => episode.episodeNumber),
  );
  return (show.currentEpisode ?? 0) <= last;
}
