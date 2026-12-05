/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { clsx, type ClassValue } from "clsx";
import { twMerge } from "tailwind-merge";
import {
  applyChoices,
  episodeState,
  isPastPosition,
  regularMarks,
  shownEpisodeState,
  type EpisodeChoice,
} from "./episodeMarks";
import { isWatchingStatus } from "./showStatus";
import type { Show, ShowStatus, TmdbSeason, TmdbSeasonDetails, TmdbShowData } from "./types";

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

export function parseTmdbData(
  raw: Show["tmdbData"] | TmdbShowData | string | null | undefined,
): TmdbShowData | null {
  if (!raw) return null;
  let parsed: TmdbShowData;
  if (typeof raw === "string") {
    try {
      parsed = JSON.parse(raw) as TmdbShowData;
    } catch {
      return null;
    }
  } else {
    parsed = raw;
  }
  if (parsed.seasons) {
    parsed = { ...parsed, seasons: parsed.seasons.map(normalizeSeason) };
  }
  return parsed;
}

// The details line on a recommendation card: the year of the first air
// date, the season count, and TMDB's vote average as a whole percentage.
// Each is left out when TMDB has nothing for it.
export function getRecommendationDetails(raw: TmdbShowData | string | null | undefined): {
  year?: string;
  seasonsCount?: number;
  rating?: number;
} | null {
  const data = parseTmdbData(raw);
  if (!data) return null;
  const firstDate = data.first_air_date ?? data.release_date;
  const year = firstDate ? firstDate.split("-")[0] : undefined;
  const seasons = data.number_of_seasons;
  const vote = data.vote_average;
  return {
    year: year || undefined,
    seasonsCount: typeof seasons === "number" && seasons > 0 ? seasons : undefined,
    rating: typeof vote === "number" && vote > 0 ? Math.round(vote * 10) : undefined,
  };
}

function normalizeSeason(s: TmdbSeason): TmdbSeason {
  return {
    ...s,
    season_number: s.season_number ?? s.seasonNumber,
    episode_count: s.episode_count ?? s.episodeCount,
    air_date: s.air_date ?? s.airDate ?? null,
    episodes: s.episodes?.map((e) => ({
      ...e,
      episode_number: e.episode_number ?? e.episodeNumber,
      air_date: e.air_date ?? e.airDate ?? null,
    })),
  };
}

// A season's episodes from stored TMDB details, in the shape the season
// route (`/api/tmdb/show/:id/season/:season`) answers, or null when only
// the count is stored. A show's details carry the episodes of the seasons
// around its latest (`episodeDateSeasonTargets`), so a picker reads them
// here and asks TMDB only for the others. Flutter's `hasStoredEpisodes`
// makes the same check.
export function storedSeasonEpisodes(
  raw: TmdbShowData | string | null | undefined,
  seasonNumber: number,
): TmdbSeasonDetails["episodes"] | null {
  const season = parseTmdbData(raw)?.seasons?.find((s) => s.season_number === seasonNumber);
  if (!season?.episodes?.length) return null;
  return season.episodes
    .filter((e) => typeof e.episode_number === "number")
    .map((e) => ({
      ...(e.id == null ? {} : { id: e.id }),
      episodeNumber: e.episode_number!,
      name: e.name || `Episode ${e.episode_number}`,
      airDate: e.air_date ?? null,
    }));
}

export function hasAiredByDate(airDate?: string | null, now = new Date()) {
  const localAirDate = parseCalendarDate(airDate);
  return !!localAirDate && localAirDate <= now;
}

function airedEpisodeCount(s: TmdbSeason, now = new Date()) {
  if (s.episodes?.length) {
    return s.episodes.filter((episode) => hasAiredByDate(episode.air_date, now)).length;
  }
  return !s.air_date || hasAiredByDate(s.air_date, now) ? (s.episode_count ?? 0) : 0;
}

function hasEpisodeAired(s: TmdbSeason, episodeNumber: number, now = new Date()) {
  if (s.episodes?.length) {
    const episode = s.episodes.find((e) => e.episode_number === episodeNumber);
    return hasAiredByDate(episode?.air_date, now);
  }
  return episodeNumber <= airedEpisodeCount(s, now);
}

// TMDB returns `name` for every season — for unnamed ones it's
// literally "Season 5". A custom name is one that diverges from
// that pattern: "Specials", "Flux", "Part I", etc.
export function getSeasonLabel(
  tmdbData: Show["tmdbData"] | TmdbShowData | null | undefined,
  seasonNumber: number,
  format: "long" | "short" = "short",
): string {
  const data = parseTmdbData(tmdbData);
  const season = data?.seasons?.find((s) => s.season_number === seasonNumber);
  const name = season?.name?.trim();
  if (name && !/^Season \d+$/i.test(name)) return name;
  return format === "long" ? `Season ${seasonNumber}` : `S${seasonNumber}`;
}

type PickerSeason = { airDate?: string | null; seasonNumber?: number; name?: string };

// TMDB has no field for what kind of season a season is, only its number and
// name, so the name decides: a season named anything but "Season N" is an
// extra, and one that starts "Season N" and adds a subtitle ("Season 12 - The
// Final Chapter") is still a regular season. Flutter's `seasonOptions`
// follows the same rule.
function isExtraSeason(s: PickerSeason): boolean {
  if (s.seasonNumber === 0) return true;
  const name = s.name?.trim();
  return !!(name && !/^Season \d+\b/i.test(name));
}

// Sort seasons for the progress picker. Extras (season_number 0
// or any season whose name doesn't start with "Season N",
// e.g. "Specials" / "Flux") are grouped first, sorted by
// air date among themselves; regular numbered seasons follow,
// also air-date sorted with season_number as fallback.
export function sortSeasonsByAirDate<T extends PickerSeason>(seasons: T[]): T[] {
  const isExtra = isExtraSeason;
  const byAirDate = (a: T, b: T) => {
    const aDate = a.airDate ? new Date(a.airDate).getTime() : NaN;
    const bDate = b.airDate ? new Date(b.airDate).getTime() : NaN;
    const aValid = !Number.isNaN(aDate);
    const bValid = !Number.isNaN(bDate);
    if (aValid && bValid && aDate !== bDate) return aDate - bDate;
    if (aValid && !bValid) return -1;
    if (!aValid && bValid) return 1;
    return (a.seasonNumber ?? 0) - (b.seasonNumber ?? 0);
  };
  return [...seasons].sort((a, b) => {
    const aExtra = isExtra(a);
    const bExtra = isExtra(b);
    if (aExtra !== bExtra) return aExtra ? -1 : 1;
    return byAirDate(a, b);
  });
}

/** The seasons a position can be in. */
export function withoutSpecials<T extends PickerSeason>(seasons: T[] | null | undefined): T[] {
  return (seasons ?? []).filter((s) => s.seasonNumber !== 0);
}

// Where a new show starts: the first regular season, because the picker
// lists specials and extras first.
export function firstRegularSeason(seasons: PickerSeason[]): number | undefined {
  const sorted = sortSeasonsByAirDate(seasons);
  return (sorted.find((s) => !isExtraSeason(s)) ?? sorted[0])?.seasonNumber;
}

// Aggregate watch progress against TMDB-aired episodes: regular ones, and
// specials not set aside (`pendingSpecials`). Used for the "X episodes
// remaining" UI string and for `hasNewContent`'s "more than one unwatched?
// quietly drop the New Releases badge" rule. Returns zeros when tmdbData is
// missing or malformed — callers that depend on aired vs unwatched should
// check `aired === 0` or fall back to other signals (e.g., totalSeasons).
export function getWatchProgress(show: Show): {
  aired: number;
  watched: number;
  unwatched: number;
} {
  const regular = regularProgress(show);
  if (!regular) return { aired: 0, watched: 0, unwatched: 0 };
  const pending = pendingSpecials(show).length;
  const { aired, watched, skipped } = regular;
  return {
    aired: aired + pending,
    watched,
    unwatched: Math.max(0, aired - watched - skipped) + pending,
  };
}

// Whether no regular episode that has aired is left to watch.
function regularDone(show: Show): boolean {
  const regular = regularProgress(show);
  return !!regular && regular.aired - regular.watched - regular.skipped <= 0;
}

function regularProgress(show: Show): { aired: number; watched: number; skipped: number } | null {
  const data = parseTmdbData(show.tmdbData);
  if (!data || !data.seasons) return null;

  const now = new Date();
  let aired = 0;
  let watched = 0;
  let skipped = 0;

  for (const s of data.seasons) {
    const seasonNum = s.season_number;
    if (seasonNum === undefined || seasonNum < 1) continue;

    const airedCount = airedEpisodeCount(s, now);
    aired += airedCount;

    if (seasonNum < show.currentSeason) {
      watched += airedCount;
    } else if (seasonNum === show.currentSeason) {
      watched += Math.min(show.currentEpisode ?? 0, airedCount);
    }

    // The position counted each marked episode by where it is.
    for (const mark of regularMarks(show)) {
      if (mark.seasonNumber !== seasonNum || !hasEpisodeAired(s, mark.episodeNumber, now)) continue;
      if (!isPastPosition(show, seasonNum, mark.episodeNumber)) watched -= 1;
      if (mark.state === "watched") watched += 1;
      if (mark.state === "skipped") skipped += 1;
    }
  }
  return { aired, watched, skipped };
}

// --- Specials ---
// Season 0 has a timeline of its own (_Specials_ under _Episode marks_ in
// docs/architecture.md). Flutter's `ShowPayloadHelper` is the
// same, and the specials cases of test/fixtures/show-parity.json hold both
// to it.
// - No position covers a special: its mark says its state, and without one it
//   is unwatched. Watching one never moves the position.
// - Every special that has aired and is neither watched nor skipped is
//   remaining, whenever it aired, and Up Next once no regular episode is
//   left, oldest first. One with no air date is left out, since it may not
//   have aired, and so is every one while season 0's episodes are not stored.
// - A show can be caught up with unwatched specials. Becoming caught up
//   (`getProgressRecord`) records the newest thing that has aired in
//   `lastAcknowledgedEpisode`, and while that is still the newest, the
//   unwatched specials are set aside: not remaining and not Up Next. Anything
//   that airs after it, an episode, a season or a special, brings them back.
// - Watching a special sets `watchingSpecials`: the user is going through
//   them, so they are not set aside, even once a new episode is watched. It
//   ends when none is left unwatched, or with I'm Caught Up.

export interface AiredSpecial {
  episode: number;
  airDate: string;
  state: "watched" | "skipped" | "unwatched";
}

// The specials that have aired, oldest first, with their state.
export function airedSpecials(show: Show, now = new Date()): AiredSpecial[] {
  const season = parseTmdbData(show.tmdbData)?.seasons?.find((s) => s.season_number === 0);
  return (season?.episodes ?? [])
    .flatMap((e) =>
      typeof e.episode_number === "number" && e.air_date && hasAiredByDate(e.air_date, now)
        ? [
            {
              episode: e.episode_number,
              airDate: e.air_date,
              state: shownEpisodeState(show, 0, e.episode_number),
            },
          ]
        : [],
    )
    .sort((a, b) =>
      a.airDate < b.airDate ? -1 : a.airDate > b.airDate ? 1 : a.episode - b.episode,
    );
}

// The unwatched specials that are remaining: none while they are set aside.
function pendingSpecials(show: Show): AiredSpecial[] {
  if (specialsSetAside(show)) return [];
  return airedSpecials(show).filter((special) => special.state === "unwatched");
}

// Caught up with what had aired, nothing newer since, and not going through
// the specials.
function specialsSetAside(show: Show): boolean {
  if (isWatchingSpecials(show)) return false;
  const newest = getNewestEpisode(show);
  return !!newest && show.lastAcknowledgedEpisode === episodeKey(newest);
}

function isWatchingSpecials(show: Show): boolean {
  return !!show.watchingSpecials;
}

// Going through the specials with no regular episode left: the card counts
// the specials as what remains, and has no separate line for them.
function inSpecials(show: Show): boolean {
  return isWatchingSpecials(show) && regularDone(show);
}

// What a card says remains ("N episodes remaining"), and what Fewest Left
// sorts by: the regular episodes left, or the unwatched specials while the
// user is going through them. Old specials otherwise appear only in the
// card's line (`getCardSpecialCount`).
export function getRemainingCount(show: Show): number {
  if (inSpecials(show)) return pendingSpecials(show).length;
  const regular = regularProgress(show);
  return regular ? Math.max(0, regular.aired - regular.watched - regular.skipped) : 0;
}

function episodeKey({ season, episode }: { season: number; episode: number }): string {
  return `S${season}E${episode}`;
}

// The specials a show's card says are there (_Seeing unwatched specials_
// under _Episode marks_ in docs/architecture.md): those that have aired and are neither
// watched nor skipped, set aside or not, since "caught up" would otherwise
// hide them. Only on a show being watched, one that is Up Next is not
// counted again, and none while the user is going through them, when the
// card counts them as what remains.
export function getCardSpecialCount(show: Show): number {
  if (show.isArchived || !isWatchingStatus(show.status) || inSpecials(show)) return 0;
  const next = getNextWatchableEpisode(show);
  return airedSpecials(show).filter(
    (special) =>
      special.state === "unwatched" && !(next?.season === 0 && next.episode === special.episode),
  ).length;
}

// The newest episode to have aired: the latest regular one, or a special if
// it aired after that. Without a date for the regular one, it stays the
// newest.
function getNewestEpisode(show: Show): { season: number; episode: number } | null {
  const aired = getLatestEpisode(show);
  const latest = aired && aired.season >= 1 ? aired : null;
  const special = airedSpecials(show).at(-1);
  if (!special) return latest;
  if (!latest) return { season: 0, episode: special.episode };
  const latestDate = episodeAirDate(show, latest);
  return latestDate && special.airDate > latestDate
    ? { season: 0, episode: special.episode }
    : latest;
}

function episodeAirDate(show: Show, { season, episode }: { season: number; episode: number }) {
  return (
    storedSeasonEpisodes(show.tmdbData, season)?.find((e) => e.episodeNumber === episode)
      ?.airDate ?? null
  );
}

// The record of becoming caught up for a show with no regular episode left:
// the newest thing that has aired. Undefined while a regular episode is left,
// or nothing is known to have aired.
export function getCaughtUpRecord(show: Show): string | undefined {
  if (!hasAiredSeasonData(show) || !regularDone(show)) return undefined;
  const newest = getNewestEpisode(show);
  return newest ? episodeKey(newest) : undefined;
}

export interface ProgressEdit {
  // Something was watched: a new position or a watched mark.
  watched: boolean;
  watchedSpecial: boolean;
  // I'm Caught Up.
  caughtUp: boolean;
}

export type ProgressRecord = Partial<Pick<Show, "lastAcknowledgedEpisode" | "watchingSpecials">>;

// What an edit of what has been watched, leaving the show as `after`, writes
// to the specials' record: only the fields that change.
// - An edit that watches something or says caught up, and leaves no regular
//   episode to watch, records the newest thing that has aired, so the
//   unwatched specials are set aside until something newer airs. Skips alone
//   record nothing.
// - Watching a special sets `watchingSpecials`. I'm Caught Up clears it, and
//   so does any edit that leaves no unwatched special (the last one watched
//   or skipped, Skip all), or finishing a later season would land in old
//   specials.
// Dismiss on New Releases records the newest thing by itself.
export function getProgressRecord(after: Show, edit: ProgressEdit): ProgressRecord {
  const record: ProgressRecord = {};
  const caughtUp = edit.watched || edit.caughtUp ? getCaughtUpRecord(after) : undefined;
  if (caughtUp !== undefined && caughtUp !== after.lastAcknowledgedEpisode) {
    record.lastAcknowledgedEpisode = caughtUp;
  }
  const anyUnwatched = airedSpecials(after).some((special) => special.state === "unwatched");
  const watching =
    edit.caughtUp || !anyUnwatched ? false : edit.watchedSpecial || isWatchingSpecials(after);
  if (watching !== isWatchingSpecials(after)) record.watchingSpecials = watching ? 1 : 0;
  return record;
}

// What Watched on a card writes to the specials' record, as
// `getProgressRecord` says, given what it watches (`getWatchedChoice`,
// `getWatchedProgressUpdate`).
export function getWatchedRecord(show: Show): ProgressRecord {
  const choice = getWatchedChoice(show);
  if (choice) {
    const { marks } = applyChoices(show, [choice]);
    return getProgressRecord(
      { ...show, marks },
      { watched: true, watchedSpecial: choice.season === 0, caughtUp: false },
    );
  }
  return getProgressRecord(
    { ...show, ...getWatchedProgressUpdate(show) },
    { watched: true, watchedSpecial: false, caughtUp: false },
  );
}

// The unwatched episodes New Releases weighs: the regular ones, and the
// specials that aired after the newest thing acknowledged (all of them while
// nothing is).
function newUnwatchedCount(show: Show): number {
  const regular = regularProgress(show);
  const regularLeft = regular ? Math.max(0, regular.aired - regular.watched - regular.skipped) : 0;
  const acknowledged = parseEpisodeKey(show.lastAcknowledgedEpisode);
  const since = acknowledged ? episodeAirDate(show, acknowledged) : null;
  const specials = airedSpecials(show).filter(
    (special) =>
      special.state === "unwatched" && (!acknowledged || (!!since && special.airDate > since)),
  ).length;
  return regularLeft + specials;
}

function parseEpisodeKey(key: string | null | undefined) {
  const match = key ? /^S(\d+)E(\d+)$/.exec(key) : null;
  return match ? { season: Number(match[1]), episode: Number(match[2]) } : null;
}

export function getLatestEpisodeFromData(
  data: Show["tmdbData"] | TmdbShowData | string | null | undefined,
) {
  const tmdbData = parseTmdbData(data);
  if (!tmdbData || !tmdbData.seasons || tmdbData.seasons.length === 0) return null;

  const now = new Date();
  const latest = tmdbData.seasons
    .map((s) => {
      if (s.season_number === undefined) return null;
      const episode = airedEpisodeCount(s, now);
      if (episode <= 0) return null;
      return { season: s.season_number, episode, airDate: s.air_date ?? "" };
    })
    .filter(
      (value): value is { season: number; episode: number; airDate: string } => value !== null,
    )
    .sort((a, b) => a.season - b.season || a.episode - b.episode)
    .at(-1);

  return latest ? { season: latest.season, episode: latest.episode } : null;
}

export function getLatestEpisode(show: Show) {
  if (!show || !show.tmdbData) return null;
  return getLatestEpisodeFromData(show.tmdbData);
}

export function hasNewContent(show: Show) {
  const latest = getNewestEpisode(show);
  if (!latest) return false;

  // Nothing is new in a show its user has not started following.
  if (!show.isArchived && show.status === "want-to-watch") return false;

  // For something that has been archived early - where the user didn't finish watching
  // - we shouldn't ever tell them that there are new episodes available
  if (show.isArchived && show.status === "archived") {
    return false;
  }

  if (shownEpisodeState(show, latest.season, latest.episode) !== "unwatched") return false;

  if (show.lastAcknowledgedEpisode === `S${latest.season}E${latest.episode}`) return false;

  // If more than one episode is unwatched we quietly drop the
  // "New Releases" badge — see AGENTS.md / docs/architecture.md
  // for the notification-fatigue rationale. Specials set aside before do not
  // count.
  if (newUnwatchedCount(show) > 1) return false;

  return latest;
}

export function getNewReleaseBadge(show: Show) {
  const latest = getNewestEpisode(show);
  if (!latest) return null;

  if (shownEpisodeState(show, latest.season, latest.episode) !== "unwatched") return null;

  if (latest.season === 0) {
    return { type: "special" as const, label: `New Special`, episode: latest.episode };
  }

  if (latest.season > show.currentSeason) {
    return {
      type: "season" as const,
      label: `New Season`,
      season: latest.season,
    };
  }

  // The marks past the position that need no watching. The latest set back to
  // unwatched, at or before the position, is one.
  const done = regularMarks(show).filter(
    (m) =>
      m.seasonNumber === latest.season &&
      m.episodeNumber < latest.episode &&
      isPastPosition(show, m.seasonNumber, m.episodeNumber) &&
      m.state !== "unwatched",
  ).length;
  return {
    type: "episode" as const,
    label: `New Episodes`,
    count: Math.max(1, latest.episode - show.currentEpisode - done),
  };
}

export function hasNewContentSince(show: Show, since?: number | null) {
  const latest = getNewestEpisode(show);
  if (!latest) return false;

  if (!show.isArchived && show.status === "want-to-watch") return false;
  if (show.isArchived && show.status === "archived") {
    return false;
  }

  if (shownEpisodeState(show, latest.season, latest.episode) !== "unwatched") return false;

  if (show.lastAcknowledgedEpisode === `S${latest.season}E${latest.episode}`) return false;

  if (newUnwatchedCount(show) > 1) return false;

  if (since != null) {
    // A missing or invalid air date falls back to generic new-content detection.
    const lastAired = parseCalendarDate(show.lastAiredDate);
    if (lastAired && lastAired.getTime() <= since) {
      return false;
    }
  }

  return latest;
}

export function hasUnacknowledgedContent(
  show: Show & { isSuspended?: boolean; suspendedSince?: number | null },
) {
  // Suspended sources only surface badges when something new arrived after the
  // suspension started. That prevents already-behind shows from resurfacing as
  // fresh releases just because their provider is inactive.
  return show.isSuspended
    ? !!hasNewContentSince(show, show.suspendedSince ?? null)
    : !!hasNewContent(show);
}

// Instants (lastWatchedAt, updatedAt, ...) are epoch milliseconds. Calendar
// dates (TMDB air dates, lastAiredDate) are "YYYY-MM-DD" strings naming a day,
// and are read as that day in local time. new Date("2026-11-01") would be UTC
// midnight, which is the previous evening west of UTC.
const CALENDAR_DATE = /^\d{4}-\d{2}-\d{2}$/;

export function parseCalendarDate(value?: string | null): Date | null {
  if (!value || !CALENDAR_DATE.test(value)) return null;
  const [year, month, day] = value.split("-").map(Number);
  return new Date(year, month - 1, day);
}

// Today's local date as "YYYY-MM-DD", for comparing with calendar dates.
export function todayCalendarDate(now = new Date()): string {
  const month = String(now.getMonth() + 1).padStart(2, "0");
  const day = String(now.getDate()).padStart(2, "0");
  return `${now.getFullYear()}-${month}-${day}`;
}

// An instant shows its local date, so a late-evening watch keeps its local
// day; a calendar date is shown as written.
export function formatDate(value?: number | string | null) {
  if (value == null || value === "") return null;
  const date = typeof value === "number" ? new Date(value) : parseCalendarDate(value);
  if (!date || Number.isNaN(date.getTime())) return null;
  return new Intl.DateTimeFormat("en-US", {
    month: "short",
    day: "numeric",
    year: "numeric",
  }).format(date);
}

export function getLastWatchedEpisodeString(show: Show) {
  const season = show.currentSeason ?? 1;
  const episode = show.currentEpisode ?? 0;
  if (episode <= 0) return `${getSeasonLabel(show.tmdbData, season)} Not started`;
  return `${getSeasonLabel(show.tmdbData, season)} E${episode}`;
}

export function getNextEpisodeString(show: Show): string | null {
  const next = getNextWatchableEpisode(show);
  if (!next) return null;
  return `${getSeasonLabel(show.tmdbData, next.season)} E${next.episode}`;
}

// Up Next: the first unwatched episode after the position, passing over marked
// ones, then the first up to it that was set back to unwatched, so a user
// moving forward is not sent back, then the oldest unwatched special, unless
// they are set aside.
export function getNextWatchableEpisode(show: Show): { season: number; episode: number } | null {
  let next = episodeAfter(show);
  while (next && episodeState(show, next.season, next.episode) !== "unwatched") {
    const after = episodeAfter({
      ...show,
      currentSeason: next.season,
      currentEpisode: next.episode,
    });
    // A season with no episodes listed names its first again.
    next =
      after &&
      isPastPosition(
        { currentSeason: next.season, currentEpisode: next.episode },
        after.season,
        after.episode,
      )
        ? after
        : null;
  }
  if (next) return next;

  const seasons = parseTmdbData(show.tmdbData)?.seasons ?? [];
  const earlier = regularMarks(show)
    .filter((m) => {
      const season = seasons.find((s) => s.season_number === m.seasonNumber);
      return (
        m.state === "unwatched" &&
        !isPastPosition(show, m.seasonNumber, m.episodeNumber) &&
        !!season &&
        hasEpisodeAired(season, m.episodeNumber)
      );
    })
    .sort((a, b) => a.seasonNumber - b.seasonNumber || a.episodeNumber - b.episodeNumber)[0];
  if (earlier) return { season: earlier.seasonNumber, episode: earlier.episodeNumber };

  const special = pendingSpecials(show)[0];
  return special ? { season: 0, episode: special.episode } : null;
}

// The episode Update Progress opens at: Up Next, which is what the user is
// about to watch, a special or a newly aired season included; with nothing
// up next, the position. Flutter's `ShowPayloadHelper.progressOpening` is the
// same, held to the fixture's `opensAt`.
export function getProgressOpening(show: Show): { season: number; episode: number | null } {
  const next = getNextWatchableEpisode(show);
  return next ?? { season: show.currentSeason ?? 1, episode: null };
}

// The episode after the position, whatever its mark, or null when it has not
// aired.
function episodeAfter(show: Show): { season: number; episode: number } | null {
  let nextEp = (show.currentEpisode ?? 0) + 1;
  let nextSeason = show.currentSeason ?? 1;

  const data = parseTmdbData(show.tmdbData);
  if (data && data.seasons) {
    const currentSeasonData = data.seasons.find((s) => s.season_number === nextSeason);
    const epCount = currentSeasonData?.episodes?.length
      ? airedEpisodeCount(currentSeasonData)
      : (currentSeasonData?.episode_count ?? 0);
    if (currentSeasonData && epCount > 0 && nextEp > epCount) {
      const nextSeasonData = data.seasons.find((s) => s.season_number === nextSeason + 1);
      const nextEpCount = nextSeasonData?.episodes?.length
        ? airedEpisodeCount(nextSeasonData)
        : (nextSeasonData?.episode_count ?? 0);
      if (nextSeasonData && nextEpCount > 0) {
        nextSeason += 1;
        nextEp = 1;
      } else {
        return null;
      }
    } else if (currentSeasonData && epCount === 0) {
      nextEp = 1;
    }

    const nextSeasonData = data.seasons.find((s) => s.season_number === nextSeason);
    if (nextSeasonData?.episodes?.length) {
      const episode = nextSeasonData.episodes.find((e) => e.episode_number === nextEp);
      if (!episode || !hasAiredByDate(episode.air_date)) return null;
    } else if (nextSeasonData?.air_date && !hasAiredByDate(nextSeasonData.air_date)) {
      return null;
    }
  }

  return { season: nextSeason, episode: nextEp };
}

// What Watched marks: an Up Next the position has passed, which is watched
// without moving it. Null when Watched moves the position instead.
export function getWatchedChoice(show: Show): EpisodeChoice | null {
  const next = getNextWatchableEpisode(show);
  if (!next || isPastPosition(show, next.season, next.episode)) return null;
  const tmdbEpisodeId = storedSeasonEpisodes(show.tmdbData, next.season)?.find(
    (episode) => episode.episodeNumber === next.episode,
  )?.id;
  return { kind: "watched", ...next, tmdbEpisodeId };
}

export function getWatchedProgressUpdate(
  show: Show,
): Pick<Show, "currentSeason" | "currentEpisode" | "status"> {
  const found = getNextWatchableEpisode(show);
  // An earlier episode is watched with a mark, which never moves the position.
  const next = found && isPastPosition(show, found.season, found.episode) ? found : null;
  return {
    currentSeason: next?.season ?? show.currentSeason ?? 1,
    currentEpisode: next?.episode ?? show.currentEpisode ?? 0,
    status: "watching",
  };
}

// Whether every regular episode that has aired has been watched or skipped,
// which is what archiving calls Completed. Archiving a show with unwatched
// episodes is Finished Early, and those shows never surface new episodes (see
// hasNewContent); a completed show does, even a returning series, because
// its user watched everything there was. An unwatched special does not stop
// it: one the user ignored would otherwise make the show Finished Early,
// which silences its next season too. Announced seasons with no aired
// episodes do not count. Without TMDB season data, reaching the last
// season counts. A movie has no episodes, so watching it is finishing it.
// Mirrored by `ShowPayloadHelper.isFullyWatched` in Flutter.
export function isFullyWatched(show: Show) {
  if (show.mediaType === "movie") return true;
  const data = parseTmdbData(show.tmdbData);
  if (data && data.seasons && data.seasons.length > 0) {
    return regularDone(show) && hasAiredSeasonData(show);
  }

  if (!show.totalSeasons) return false;
  if (show.currentSeason < show.totalSeasons) return false;
  return true;
}

export function getUnwatchedCount(show: Show) {
  return getWatchProgress(show).unwatched;
}

// Whether TMDB data shows an aired episode. Callers treat "nothing
// unwatched" as caught up only when this holds, so a show with no TMDB
// data (entered by hand) is not caught up: there is nothing to compare its
// position against, and it stays in Available until its user says
// otherwise (`caught-up`). Mirrored by `ShowPayloadHelper.hasAiredSeasonData` in Flutter.
export function hasAiredSeasonData(show: Show): boolean {
  const data = parseTmdbData(show.tmdbData);
  if (!data) return false;
  return (data.seasons ?? []).some((s) => (s.season_number ?? 0) > 0 && airedEpisodeCount(s) > 0);
}

// Whether there is nothing to watch: worked out from the position and what
// has aired, or where nothing is known to have aired, what the user said.
export function isCaughtUp(show: Show): boolean {
  if (!hasAiredSeasonData(show)) return show.status === "caught-up";
  return getUnwatchedCount(show) === 0;
}

export type LibraryBadgeStatus = "new" | Show["status"];

// Whether an archived show is listed and badged as Completed rather than
// Archived (finished early). Archive writes `completed` when every aired
// episode was watched; any other status was stopped partway. Decided from
// the stored status, not from episodes, so it does not change as new ones
// air.
export function isCompletedArchive(show: Pick<Show, "status">): boolean {
  return show.status === "completed";
}

// The status Add Show's search badge names for a show already in the
// library: an archived show reads Completed or Archived by the rule that
// picks its archive group, so search agrees with the Library. Flutter's
// `ShowPayloadHelper.trackedStatus` is the same.
export function getTrackedStatus(show: Pick<Show, "status" | "isArchived">): ShowStatus {
  if (!show.isArchived) return show.status;
  return isCompletedArchive(show) ? "completed" : "archived";
}

// The Library card's status badge. An archived show reads Completed or
// Archived by `isCompletedArchive`, the rule that picks its archive group,
// so the badge and the group always agree, even after new episodes air;
// never "caught up", which means waiting on new episodes. `hasNew` is
// passed in because suspended shows only count content that arrived after
// the suspension.
export function getLibraryBadgeStatus(show: Show, hasNew: boolean): LibraryBadgeStatus {
  if (hasNew) return "new";
  if (show.isArchived) return isCompletedArchive(show) ? "completed" : "archived";
  if (show.status === "want-to-watch") return show.status;
  return isCaughtUp(show) ? "caught-up" : "watching";
}
