/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { clsx, type ClassValue } from 'clsx';
import { twMerge } from 'tailwind-merge';
import type { Show, TmdbSeason, TmdbShowData } from './types';

export function cn(...inputs: ClassValue[]) {
  return twMerge(clsx(inputs));
}

// --- TMDB data helpers ---
//
// `Show.tmdbData` is `string | TmdbShowData | null`: rows read from
// the SQLite API arrive as JSON-encoded strings, while the search
// and details endpoints return the parsed object inline. Older
// cached rows additionally carry camelCase season aliases
// (`seasonNumber`, `episodeCount`, `airDate`) instead of the
// canonical snake_case fields. `parseTmdbData` is the single point
// where that variance is resolved: it accepts any of the three
// representations, returns a normalized `TmdbShowData` (or null on
// junk), and shifts every camelCase alias onto its snake_case home
// so downstream helpers can stop hedging with `?? `.

export function parseTmdbData(raw: Show['tmdbData'] | TmdbShowData | string | null | undefined): TmdbShowData | null {
  if (!raw) return null;
  let parsed: TmdbShowData;
  if (typeof raw === 'string') {
    try { parsed = JSON.parse(raw) as TmdbShowData; } catch { return null; }
  } else {
    parsed = raw;
  }
  if (parsed.seasons) {
    parsed = { ...parsed, seasons: parsed.seasons.map(normalizeSeason) };
  }
  return parsed;
}

function normalizeSeason(s: TmdbSeason): TmdbSeason {
  return {
    ...s,
    season_number: s.season_number ?? s.seasonNumber,
    episode_count: s.episode_count ?? s.episodeCount,
    air_date: s.air_date ?? s.airDate ?? null,
  };
}

// Aggregate watch progress against TMDB-aired episodes. Used for the
// "X episodes remaining" UI string and for `hasNewContent`'s "more
// than one unwatched? quietly drop the New Releases badge" rule.
// Returns zeros when tmdbData is missing or malformed — callers that
// depend on aired vs unwatched should check `aired === 0` or fall
// back to other signals (e.g., totalSeasons).
export function getWatchProgress(show: Show): { aired: number; watched: number; unwatched: number } {
  const data = parseTmdbData(show.tmdbData);
  if (!data || !data.seasons) return { aired: 0, watched: 0, unwatched: 0 };

  const now = new Date();
  let aired = 0;
  let watched = 0;

  for (const s of data.seasons) {
    const seasonNum = s.season_number;
    const epCount = s.episode_count ?? 0;
    if (seasonNum === undefined || seasonNum === 0) continue;

    if (!s.air_date || new Date(s.air_date) <= now) {
      aired += epCount;
    }

    if (seasonNum < show.currentSeason) {
      watched += epCount;
    } else if (seasonNum === show.currentSeason) {
      watched += Math.min(show.currentEpisode ?? 0, epCount);
    }
  }

  return { aired, watched, unwatched: Math.max(0, aired - watched) };
}

export function getLatestEpisodeFromData(data: Show['tmdbData'] | TmdbShowData | string | null | undefined) {
  const tmdbData = parseTmdbData(data);
  if (!tmdbData || !tmdbData.seasons || tmdbData.seasons.length === 0) return null;

  const now = new Date();
  const airedSeasons = tmdbData.seasons.filter((s) => {
    if (s.season_number === 0) return false;
    if (!s.air_date) return false;
    return new Date(s.air_date) <= now;
  });

  if (airedSeasons.length === 0) return null;
  const latestSeason = airedSeasons[airedSeasons.length - 1];
  return {
    season: latestSeason.season_number ?? 0,
    episode: latestSeason.episode_count ?? 0,
  };
}

export function getLatestEpisode(show: Show) {
  if (!show || !show.tmdbData) return null;
  return getLatestEpisodeFromData(show.tmdbData);
}

export function hasNewContent(show: Show) {
  const latest = getLatestEpisode(show);
  if (!latest) return false;

  // For something that has been archived early - where the user didn't finish watching
  // - we shouldn't ever tell them that there are new episodes available
  if (show.isArchived && show.status === 'archived') {
    return false;
  }

  const isAhead = latest.season > show.currentSeason || (latest.season === show.currentSeason && latest.episode > show.currentEpisode);
  if (!isAhead) return false;

  if (show.lastAcknowledgedEpisode === `S${latest.season}E${latest.episode}`) return false;

  // If more than one episode is unwatched we quietly drop the
  // "New Releases" badge — see AGENTS.md / docs/architecture.md
  // for the notification-fatigue rationale.
  if (getWatchProgress(show).unwatched > 1) return false;

  return latest;
}

export function hasUnacknowledgedContent(show: Show) {
  // We use the same shared helper logic (hasNewContent) across all library tabs
  // (Active, Suspended, Archived) to determine if a notification badge should be shown.
  // This consistently applies the "Early Archive/Suspend New Episode Notification Rule"
  // (documented in AGENTS.md and docs/architecture.md).
  return !!hasNewContent(show);
}

export function hasNewSeasonAnnounced(show: Show): number | false {
  const data = parseTmdbData(show.tmdbData);
  if (!data || !data.seasons) return false;
  // Find the highest season that has 0 episodes and is greater than or equal to current season
  const announcedSeason = data.seasons.find(
    (s) => s.season_number !== undefined && s.season_number > 0 && s.episode_count === 0 && s.season_number >= show.currentSeason,
  );
  if (!announcedSeason) return false;
  // Don't show "announced" if the show is ended or canceled
  if (data.status === 'Ended' || data.status === 'Canceled') return false;
  return announcedSeason.season_number ?? false;
}

export function formatDate(dateStr?: string | null) {
  if (!dateStr) return null;
  try {
    const date = new Date(dateStr);
    return new Intl.DateTimeFormat('en-US', {
      month: 'short',
      day: 'numeric',
      year: 'numeric',
    }).format(date);
  } catch (e) {
    return dateStr;
  }
}

export function getNextEpisodeString(show: Show) {
  let nextEp = (show.currentEpisode || 0) + 1;
  let nextSeason = show.currentSeason || 1;

  const data = parseTmdbData(show.tmdbData);
  if (data && data.seasons) {
    const currentSeasonData = data.seasons.find((s) => s.season_number === nextSeason);
    const epCount = currentSeasonData?.episode_count ?? 0;
    if (currentSeasonData && epCount > 0 && nextEp > epCount) {
      const nextSeasonData = data.seasons.find((s) => s.season_number === nextSeason + 1);
      const nextEpCount = nextSeasonData?.episode_count ?? 0;
      if (nextSeasonData && nextEpCount > 0) {
        nextSeason += 1;
        nextEp = 1;
      } else {
        nextEp = epCount;
      }
    } else if (currentSeasonData && epCount === 0) {
      nextEp = 1;
    }
  }

  return `S${nextSeason} E${nextEp}`;
}

export function isFullyWatched(show: Show) {
  const data = parseTmdbData(show.tmdbData);
  if (data && data.seasons && data.seasons.length > 0) {
    if (data.status === 'Returning Series' || data.status === 'In Production') return false;
    const numberedSeasons = data.seasons.filter((s) => (s.season_number ?? 0) > 0);
    if (numberedSeasons.length === 0) return false;
    const maxSeason = Math.max(...numberedSeasons.map((s) => s.season_number ?? 0));
    if (show.currentSeason < maxSeason) return false;
    const lastSeason = data.seasons.find((s) => s.season_number === maxSeason);
    const lastEpCount = lastSeason?.episode_count ?? 0;
    if (!lastSeason || lastEpCount === 0) return false;
    if (show.currentEpisode < lastEpCount) return false;
    return true;
  }

  if (!show.totalSeasons) return false;
  if (show.currentSeason < show.totalSeasons) return false;
  return true;
}

export function getUnwatchedCount(show: Show) {
  return getWatchProgress(show).unwatched;
}
