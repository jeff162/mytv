import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import { addedStatus, convertedStatus, statusAfterProgress } from "../../src/lib/showStatus";

const { default: Database } = await import("better-sqlite3");
const { applyMigrations, buildBaseSchema } = await import("../../database-migrations");
const { upgradeBackupFormat } = await import("../backupFormat");

type Row = Record<string, unknown>;
const fixture = JSON.parse(
  readFileSync(new URL("../../test/fixtures/show-status.json", import.meta.url), "utf8"),
) as {
  converted: Array<{ id: string; show: Row; expected: string }>;
  added: Array<{ id: string; added: Row; expected: string }>;
  progress: Array<{ id: string; progress: Row; expected: string }>;
};

test("show status: converted", () => {
  for (const { id, show, expected } of fixture.converted) {
    const input = { isArchived: false, isMovie: false, hasAired: false, ...show };
    assert.equal(convertedStatus(input as Parameters<typeof convertedStatus>[0]), expected, id);
  }
});

test("show status: added", () => {
  for (const { id, added, expected } of fixture.added) {
    const input = {
      isMovie: false,
      start: false,
      caughtUp: false,
      hasAired: false,
      episode: 0,
      season: 1,
      firstSeason: 1,
      ...added,
    };
    assert.equal(addedStatus(input), expected, id);
  }
});

test("show status: after Update Progress", () => {
  for (const { id, progress, expected } of fixture.progress) {
    const input = {
      isArchived: false,
      moved: false,
      caughtUp: false,
      hasAired: false,
      ...progress,
    };
    assert.equal(
      statusAfterProgress(input as Parameters<typeof statusAfterProgress>[0]),
      expected,
      id,
    );
  }
});

const AIRED = JSON.stringify({
  seasons: [{ season_number: 1, episode_count: 3, air_date: "2020-01-01" }],
});

// A fixture case as a stored show.
function row({ show }: { show: Row }, index: number) {
  return {
    id: `show-${index}`,
    title: `Show ${index}`,
    status: (show.status as string | undefined) ?? null,
    isArchived: show.isArchived ? 1 : 0,
    mediaType: show.isMovie ? "movie" : "tv",
    currentSeason: (show.currentSeason as number | undefined) ?? 1,
    currentEpisode: (show.currentEpisode as number | undefined) ?? 0,
    lastWatchedAt: (show.lastWatchedAt as number | undefined) ?? null,
    tmdbData: show.hasAired ? AIRED : null,
  };
}

test("migration 37 converts every show's status and nothing else", () => {
  const db = new Database(":memory:");
  buildBaseSchema(db);
  const insert = db.prepare(
    `INSERT INTO shows (id, userId, profileId, title, status, isArchived, mediaType, currentSeason,
       currentEpisode, lastWatchedAt, tmdbData, updatedAt)
     VALUES (@id, 'local', 'p1', @title, @status, @isArchived, @mediaType, @currentSeason,
       @currentEpisode, @lastWatchedAt, @tmdbData, 7)`,
  );
  fixture.converted.forEach((c, index) => insert.run(row(c, index)));
  db.pragma("user_version = 36");
  applyMigrations(db, 37);

  const rows = db.prepare("SELECT id, status, updatedAt FROM shows").all() as Row[];
  fixture.converted.forEach(({ id, expected }, index) => {
    const show = rows.find((r) => r.id === `show-${index}`);
    assert.equal(show?.status, expected, id);
    assert.equal(show?.updatedAt, 7);
  });
});

test("a format 7 backup's statuses are converted, and a current one's are not", () => {
  const shows = fixture.converted.map(row);
  const upgraded = upgradeBackupFormat({ backupFormat: 7, shows });
  assert.ok(upgraded.ok);
  assert.deepEqual(
    (upgraded.backup.shows as Row[]).map((show) => show.status),
    fixture.converted.map((c) => c.expected),
  );
  const current = upgradeBackupFormat({ backupFormat: 8, shows });
  assert.ok(current.ok);
  assert.deepEqual(
    (current.backup.shows as Row[]).map((show) => show.status),
    shows.map((show) => show.status),
  );
});
