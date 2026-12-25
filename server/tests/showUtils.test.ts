import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import {
  formatDate,
  getNextEpisodeString,
  getRecommendationDetails,
  getWatchProgress,
  getWatchedProgressUpdate,
  hasAiredByDate,
  hasNewContent,
  parseTmdbData,
  firstRegularSeason,
  sortSeasonsByAirDate,
  storedSeasonEpisodes,
  todayCalendarDate,
} from "../../src/lib/utils";
import type { Show } from "../../src/lib/types";

const baseShow: Show = {
  id: "show-1",
  title: "Scheduled Show",
  service: "Streaming",
  mediaType: "tv",
  tmdbId: 101,
  currentSeason: 1,
  currentEpisode: 5,
  status: "watching",
  posterUrl: null,
  nextEpisodeReleaseDate: null,
  lastAiredDate: null,
  totalSeasons: 1,
  totalEpisodes: 7,
  tmdbData: null,
  isArchived: 0,
  lastAcknowledgedEpisode: null,
  rating: null,
  suggestToOthers: 0,
  comments: null,
  lastWatchedAt: null,
};

test("future-dated episode rows do not count as available content", () => {
  const show: Show = {
    ...baseShow,
    tmdbData: {
      status: "Returning Series",
      seasons: [
        {
          season_number: 1,
          episode_count: 7,
          air_date: "2026-01-01",
          episodes: [
            ...Array.from({ length: 5 }, (_, index) => ({
              episode_number: index + 1,
              air_date: "2026-01-01",
            })),
            { episode_number: 6, air_date: "2099-01-01" },
            { episode_number: 7, air_date: "2099-01-08" },
          ],
        },
      ],
    },
  };

  assert.deepEqual(getWatchProgress(show), {
    aired: 5,
    watched: 5,
    unwatched: 0,
  });
  assert.equal(getNextEpisodeString(show), null);
  assert.equal(hasNewContent(show), false);
  assert.deepEqual(getWatchedProgressUpdate(show), {
    currentSeason: 1,
    currentEpisode: 5,
    status: "watching",
  });
});

test("aired episode rows become available content", () => {
  const show: Show = {
    ...baseShow,
    tmdbData: {
      status: "Returning Series",
      seasons: [
        {
          season_number: 1,
          episode_count: 7,
          air_date: "2026-01-01",
          episodes: [
            ...Array.from({ length: 6 }, (_, index) => ({
              episode_number: index + 1,
              air_date: "2026-01-01",
            })),
            { episode_number: 7, air_date: "2099-01-08" },
          ],
        },
      ],
    },
  };

  assert.deepEqual(getWatchProgress(show), {
    aired: 6,
    watched: 5,
    unwatched: 1,
  });
  assert.equal(getNextEpisodeString(show), "S1 E6");
  assert.equal(!!hasNewContent(show), true);
  assert.deepEqual(getWatchedProgressUpdate(show), {
    currentSeason: 1,
    currentEpisode: 6,
    status: "watching",
  });
});

// Calendar dates name a local day. Run in a non-UTC zone so a UTC machine
// (like CI) can't hide them being read as UTC midnight, which is the
// previous evening west of UTC.
function withTimeZone(timeZone: string, run: () => void): void {
  const previous = process.env.TZ;
  process.env.TZ = timeZone;
  try {
    run();
  } finally {
    if (previous === undefined) delete process.env.TZ;
    else process.env.TZ = previous;
  }
}

test("formatDate shows instants on their local day and calendar dates as written", () => {
  withTimeZone("America/New_York", () => {
    // 01:30 UTC on Nov 1 is the evening of Oct 31 in New York.
    assert.equal(formatDate(Date.UTC(2026, 10, 1, 1, 30)), "Oct 31, 2026");
    assert.equal(formatDate("2026-11-01"), "Nov 1, 2026");
    assert.equal(formatDate(null), null);
  });
});

test("calendar dates compare against the local day", () => {
  withTimeZone("America/New_York", () => {
    // 9pm Oct 31 in New York is already Nov 1 in UTC.
    const lateEvening = new Date(Date.UTC(2026, 10, 1, 1, 0));
    assert.equal(todayCalendarDate(lateEvening), "2026-10-31");
    assert.equal(hasAiredByDate("2026-11-01", lateEvening), false);
    assert.equal(hasAiredByDate("2026-10-31", lateEvening), true);
  });
});

test("a recommendation card reads year, seasons and rating from stored TMDB details", () => {
  assert.deepEqual(
    getRecommendationDetails(
      JSON.stringify({ first_air_date: "2022-02-18", number_of_seasons: 2, vote_average: 8.66 }),
    ),
    { year: "2022", seasonsCount: 2, rating: 87 },
  );
  // TMDB with no air date, seasons or votes leaves each part out.
  assert.deepEqual(
    getRecommendationDetails({ first_air_date: "", number_of_seasons: 0, vote_average: 0 }),
    {
      year: undefined,
      seasonsCount: undefined,
      rating: undefined,
    },
  );
  assert.equal(getRecommendationDetails(null), null);
});

test("a season's stored episodes are read in the season route's shape", () => {
  const tmdbData = {
    seasons: [
      { season_number: 1, episode_count: 8 },
      {
        season_number: 2,
        episode_count: 2,
        episodes: [
          { id: 71, episode_number: 1, name: "Pilot", air_date: "2025-01-01" },
          { episode_number: 2, name: "", air_date: null },
        ],
      },
    ],
  };
  const season2 = [
    { id: 71, episodeNumber: 1, name: "Pilot", airDate: "2025-01-01" },
    { episodeNumber: 2, name: "Episode 2", airDate: null },
  ];
  assert.deepEqual(storedSeasonEpisodes(tmdbData, 2), season2);
  assert.deepEqual(storedSeasonEpisodes(JSON.stringify(tmdbData), 2), season2);
  // Only a count: Add Show asks TMDB for these.
  assert.equal(storedSeasonEpisodes(tmdbData, 1), null);
  assert.equal(storedSeasonEpisodes(tmdbData, 4), null);
  assert.equal(storedSeasonEpisodes(null, 1), null);
});

test('a season named "Season N" with a subtitle is a regular season, not an extra', () => {
  const seasons = [
    { seasonNumber: 0, name: "Specials", airDate: "2018-03-01" },
    { seasonNumber: 12, name: "Season 12 - The Final Chapter", airDate: "2017-01-03" },
    { seasonNumber: 13, name: "Webisodes", airDate: "2016-01-01" },
    { seasonNumber: 1, name: "Season 1", airDate: "2005-09-13" },
  ];
  assert.deepEqual(
    sortSeasonsByAirDate(seasons).map((s) => s.seasonNumber),
    [13, 0, 1, 12],
  );
  assert.equal(firstRegularSeason(seasons), 1);
});

test("TMDB details read the same stored as text or already parsed, and junk is none", () => {
  const details = JSON.parse(
    readFileSync(new URL("../../test/fixtures/tmdb-movie-details.json", import.meta.url), "utf8"),
  );
  assert.deepEqual(parseTmdbData(JSON.stringify(details)), details);
  assert.equal(parseTmdbData(details), details);
  for (const none of [null, undefined, "", "null", '{"id": 1', "<html>"]) {
    assert.equal(parseTmdbData(none), null, String(none));
  }
});
