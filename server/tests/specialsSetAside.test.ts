import assert from "node:assert/strict";
import Database from "better-sqlite3";
import test from "node:test";

import { applyMigrations, buildBaseSchema } from "../../database-migrations";
import { upgradeBackupFormat } from "../backupFormat";

// A show with no regular episode left when unwatched specials began to count
// sets them aside (getCaughtUpRecord in src/lib/utils.ts), so none comes back
// for specials it already had: in the database (migration 41) and in an older
// backup (format 11).

const tmdbData = JSON.stringify({
  seasons: [
    {
      season_number: 0,
      episode_count: 1,
      episodes: [{ episode_number: 1, air_date: "2019-06-01" }],
    },
    {
      season_number: 1,
      episode_count: 2,
      episodes: [
        { episode_number: 1, air_date: "2020-01-01" },
        { episode_number: 2, air_date: "2020-01-08" },
      ],
    },
  ],
});

// A special that aired after the last episode.
const laterSpecial = tmdbData.replace("2019-06-01", "2022-06-01");

// Caught up, caught up with a special newest, partway, caught up by skipping
// the last episode, and a movie.
const shows = [
  { id: "done", mediaType: "tv", currentEpisode: 2, tmdbData },
  { id: "special", mediaType: "tv", currentEpisode: 2, tmdbData: laterSpecial },
  { id: "partway", mediaType: "tv", currentEpisode: 1, tmdbData },
  { id: "skipped", mediaType: "tv", currentEpisode: 1, tmdbData },
  { id: "movie", mediaType: "movie", currentEpisode: 0, tmdbData: null },
];
const skip = { showId: "skipped", seasonNumber: 1, episodeNumber: 2, state: "skipped" };
const expected = { done: "S1E2", special: "S0E1", partway: "S1E1", skipped: "S1E2", movie: "S1E1" };

test("migration 41 records the newest episode for a show with none left to watch", () => {
  const db = new Database(":memory:");
  buildBaseSchema(db);
  const insert = db.prepare(
    `INSERT INTO shows (id, userId, profileId, title, mediaType, currentSeason, currentEpisode,
       tmdbData, lastAcknowledgedEpisode, updatedAt)
     VALUES (@id, 'local', 'p', @id, @mediaType, 1, @currentEpisode, @tmdbData, 'S1E1', 7)`,
  );
  shows.forEach((show) => insert.run(show));
  db.prepare(
    `INSERT INTO episode_marks (id, userId, profileId, showId, seasonNumber, episodeNumber, state,
       updatedAt) VALUES ('skipped:1:2', 'local', 'p', @showId, @seasonNumber, @episodeNumber,
       @state, 1)`,
  ).run(skip);
  db.pragma("user_version = 40");
  applyMigrations(db, 41);

  const rows = db
    .prepare("SELECT id, lastAcknowledgedEpisode, updatedAt FROM shows")
    .all() as any[];
  for (const row of rows) {
    assert.equal(row.lastAcknowledgedEpisode, expected[row.id as keyof typeof expected], row.id);
    assert.equal(row.updatedAt, 7);
  }
  db.close();
});

test("an older backup's shows with none left to watch record the newest episode", () => {
  const upgraded = upgradeBackupFormat({
    backupFormat: 10,
    shows: shows.map((show) => ({ ...show, currentSeason: 1, lastAcknowledgedEpisode: "S1E1" })),
    episodeMarks: [skip],
  });
  assert.ok(upgraded.ok);
  const acknowledged = Object.fromEntries(
    (upgraded.backup.shows as any[]).map((show) => [show.id, show.lastAcknowledgedEpisode]),
  );
  assert.deepEqual(acknowledged, expected);
});
