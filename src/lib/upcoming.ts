/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- What is coming ---
// What a show's Library and Caught Up cards say is coming, and what groups
// Caught Up. Flutter's `upcoming.dart` is the same, and the shared fixture
// `test/fixtures/show-parity.json` holds both to it.
// - A date is the earliest after `today`, from TMDB data alone: the stored
//   `nextEpisodeReleaseDate` outlives a date TMDB withdraws. Today's own does
//   not count, because TMDB can still name an episode as next after it was
//   watched. A season's own date counts when none of its episodes has one.
// - A season and a date is a new season. A date alone is mid-season, or a
//   special, which belongs to no season its user is following.
// - A season alone is announced, and a date wins over it. An ended show has no
//   announced season, but can have a date.
// - A show archived early has nothing coming: its user stopped following it.
// - Dates are compared as text with `today`, never with the clock, so a list
//   and its cards agree through midnight.

import type { Show, TmdbSeason } from "./types";
import {
  formatDate,
  getSeasonLabel,
  isCompletedArchive,
  parseCalendarDate,
  parseTmdbData,
  todayCalendarDate,
} from "./utils";

export interface Upcoming {
  season: number | null;
  date: string | null;
}

const calendarDates = (dates: Array<string | null | undefined>) =>
  dates.filter((date): date is string => parseCalendarDate(date) !== null);

const episodeDates = (season: TmdbSeason) =>
  calendarDates((season.episodes ?? []).map((episode) => episode.air_date));

function airDates(season: TmdbSeason): string[] {
  const dates = episodeDates(season);
  return dates.length > 0 ? dates : calendarDates([season.air_date]);
}

export function getUpcoming(show: Show, today = todayCalendarDate()): Upcoming | null {
  if (show.isArchived && !isCompletedArchive(show)) return null;
  const data = parseTmdbData(show.tmdbData);
  if (!data) return null;
  const seasons = data.seasons ?? [];
  const next = data.next_episode_to_air;

  const coming = [
    ...seasons.flatMap((s) => airDates(s).map((date) => ({ date, season: s.season_number ?? 0 }))),
    ...calendarDates([next?.air_date]).map((date) => ({ date, season: next?.season_number ?? 0 })),
  ].filter(({ date }) => date > today);

  if (coming.length > 0) {
    const date = coming.map((item) => item.date).sort()[0];
    const season = coming.find((item) => item.date === date && item.season > 0)?.season;
    const listed = seasons.find((s) => s.season_number === season);
    const known = listed ? calendarDates([...episodeDates(listed), listed.air_date]) : [];
    const starts =
      known.length > 0
        ? known.every((day) => day > today)
        : next?.season_number === season && next?.episode_number === 1;
    return { season: season !== undefined && starts ? season : null, date };
  }

  if (data.status === "Ended" || data.status === "Canceled") return null;
  const announced = seasons.find(
    (s) =>
      (s.season_number ?? 0) > 0 &&
      s.season_number! >= (show.currentSeason ?? 1) &&
      ((s.episode_count ?? 0) === 0 || (!!s.episodes?.length && airDates(s).length === 0)),
  );
  return announced ? { season: announced.season_number!, date: null } : null;
}

export function upcomingText(show: Show, today = todayCalendarDate()): string | null {
  const upcoming = getUpcoming(show, today);
  if (!upcoming) return null;
  return [
    upcoming.season === null ? null : getSeasonLabel(show.tmdbData, upcoming.season),
    upcoming.date === null ? "Announced" : `Coming ${formatDate(upcoming.date)}`,
  ]
    .filter(Boolean)
    .join(" ");
}
