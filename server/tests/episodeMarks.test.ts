import assert from "node:assert/strict";
import Database from "better-sqlite3";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import type { Show } from "../../src/lib/types";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-episode-marks-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { applyMigrations, buildBaseSchema } = await import("../../database-migrations");
const { getNewReleaseBadge } = await import("../../src/lib/utils");
const { computeIntegrityHash } = await import("../routes/dataIO");
const routes = [
  (await import("../routes/dataIO")).default,
  (await import("../routes/shows")).default,
  (await import("../routes/sync")).default,
];

// Requests without x-profile-id act as `primary-user`.
const PROFILE = "primary-user";
db.prepare("INSERT INTO profiles (id, name, shareSecret) VALUES (?, 'Primary', 'PRIMARY1')").run(
  PROFILE,
);

const app = express();
app.use(express.json({ limit: "50mb" }));
routes.forEach((route) => app.use(route));
const server = await new Promise<import("node:http").Server>((resolve) => {
  const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
});
const baseUrl = `http://127.0.0.1:${(server.address() as import("node:net").AddressInfo).port}`;

test.after(() => {
  server.close();
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec("DELETE FROM sync_operations; DELETE FROM shows; DELETE FROM episode_marks;");
  db.prepare("INSERT INTO shows (id, userId, profileId, title) VALUES ('s', 'local', ?, 'S')").run(
    PROFILE,
  );
});

const mark = (changes: Record<string, unknown> = {}) => ({
  showId: "s",
  seasonNumber: 1,
  episodeNumber: 2,
  state: "skipped",
  tmdbEpisodeId: 99,
  updatedAt: 1000,
  ...changes,
});

let sent = 0;
async function push(payload: Record<string, unknown>, entityId = "s:1:2", action = "create") {
  const response = await fetch(`${baseUrl}/api/sync/push`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      deviceId: "device",
      cursor: 0,
      operations: [
        {
          operationId: `op-${++sent}`,
          deviceId: "device",
          profileId: PROFILE,
          entityType: "episode_mark",
          entityId,
          action,
          payload,
          createdAt: 5000,
        },
      ],
    }),
  });
  assert.equal(response.status, 200, await response.clone().text());
  const body = (await response.json()) as {
    errors: Array<{ error: string }>;
    conflicts: unknown[];
  };
  assert.deepEqual(body.conflicts, []);
  return body.errors.map(({ error }) => error);
}
const stored = () =>
  db.prepare("SELECT id, state, tmdbEpisodeId, updatedAt FROM episode_marks ORDER BY id").all();
const get = async (url: string) => (await fetch(`${baseUrl}${url}`)).json();

test("the newest edit of a mark wins, and devices are sent it as stored", async () => {
  assert.deepEqual(await push(mark()), []);
  assert.deepEqual(await push(mark({ state: "watched", updatedAt: 900 })), ["stale episode mark"]);
  const id = { id: "s:1:2", tmdbEpisodeId: 99 };
  assert.deepEqual(stored(), [{ ...id, state: "skipped", updatedAt: 1000 }]);

  // A later edit from a device that does not know TMDB's id keeps it.
  assert.deepEqual(
    await push(mark({ state: "unwatched", updatedAt: 1100, tmdbEpisodeId: null })),
    [],
  );
  assert.deepEqual(stored(), [{ ...id, state: "unwatched", updatedAt: 1100 }]);

  const { operations } = await get("/api/sync/pull?since=0&deviceId=other");
  const pulled = operations.map((op: any) => [op.payload.state, op.payload.tmdbEpisodeId]);
  assert.deepEqual(pulled, [
    ["skipped", 99],
    ["unwatched", 99],
  ]);
});

test("a mark and a progress edit made apart both apply", async () => {
  const version = () =>
    (db.prepare("SELECT progressVersion FROM shows").get() as any).progressVersion;
  const before = version();
  await push(mark());
  assert.equal(version(), before);
});

test("a mark that cannot be used is refused and not sent to devices", async () => {
  for (const changes of [
    { state: "maybe" },
    { episodeNumber: 0 },
    { seasonNumber: -1 },
    { seasonNumber: 1.5 },
    { updatedAt: null },
    // The id names another episode.
    { episodeNumber: 3 },
  ]) {
    assert.deepEqual(await push(mark(changes)), ["invalid episode mark"], JSON.stringify(changes));
  }
  assert.deepEqual(await push(mark({ showId: "gone" }), "gone:1:2"), [
    "stale episode mark after its show's delete",
  ]);
  db.exec("INSERT INTO shows (id, userId, profileId, title) VALUES ('o', 'local', 'other', 'O')");
  assert.deepEqual(await push(mark({ showId: "o" }), "o:1:2"), [
    "stale episode mark after its show's delete",
  ]);
  assert.deepEqual(stored(), []);
  assert.equal((db.prepare("SELECT COUNT(*) AS n FROM sync_operations").get() as any).n, 0);
});

test("a show's marks come with it, and go with it", async () => {
  await push(mark());
  assert.deepEqual(
    (await get("/api/sync/snapshot")).episodeMarks.map((row: any) => row.id),
    ["s:1:2"],
  );
  const [show] = await get("/api/shows");
  assert.deepEqual([show.marks[0].episodeNumber, show.marks[0].state], [2, "skipped"]);
  // The snapshot's shows are rows as stored, which devices keep whole.
  assert.ok(!("marks" in (await get("/api/sync/snapshot")).shows[0]));

  await fetch(`${baseUrl}/api/shows/s`, { method: "DELETE" });
  assert.deepEqual(stored(), []);
});

test("a full backup carries marks, replaced or merged", async () => {
  await push(mark());
  const { integrityHash: _, ...backup } = await get("/api/export?type=full");
  const restore = async (strategy: string) => {
    const response = await fetch(`${baseUrl}/api/import`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        backup: { ...backup, integrityHash: computeIntegrityHash(backup) },
        strategy,
      }),
    });
    assert.equal(response.status, 200, await response.clone().text());
  };
  const original = { id: "s:1:2", state: "skipped", tmdbEpisodeId: 99, updatedAt: 1000 };

  // A mark of a show the backup lacks goes too, however it came to be there.
  db.prepare(
    "INSERT INTO episode_marks (id, userId, profileId, showId, seasonNumber, episodeNumber, state, updatedAt) VALUES ('x:1:1', 'local', ?, 'x', 1, 1, 'watched', 1)",
  ).run(PROFILE);
  await push(mark({ state: "watched", updatedAt: 2000 }));
  await restore("additive");
  assert.deepEqual(stored()[0], { ...original, state: "watched", updatedAt: 2000 });
  // Nor is one restored whose show the backup lacks.
  backup.episodeMarks.push({ ...backup.episodeMarks[0], id: "y:1:2", showId: "y" });
  await restore("replace");
  assert.deepEqual(stored(), [original]);
});

test("the new episode count leaves out marked episodes", () => {
  const count = (marks: Show["marks"]) =>
    getNewReleaseBadge({
      currentSeason: 1,
      currentEpisode: 1,
      marks,
      tmdbData: { seasons: [{ season_number: 1, episode_count: 4, air_date: "2020-01-01" }] },
    } as Show)?.count;
  assert.equal(count([]), 3);
  assert.equal(count([{ seasonNumber: 1, episodeNumber: 2, state: "skipped" }]), 2);
  assert.equal(count([{ seasonNumber: 1, episodeNumber: 1, state: "watched" }]), 3);
  assert.equal(count([{ seasonNumber: 1, episodeNumber: 4, state: "skipped" }]), undefined);
});

test("migration 38 adds the table, and a show's delete takes its marks", () => {
  const old = new Database(":memory:");
  buildBaseSchema(old);
  old.exec("DROP TRIGGER episode_marks_show_deleted; DROP TABLE episode_marks;");
  old.pragma("user_version = 37");
  applyMigrations(old, 38);
  old.exec(`
    INSERT INTO shows (id, userId, profileId, title) VALUES ('a', 'local', 'p', 'A'), ('b', 'local', 'p', 'B');
    INSERT INTO episode_marks VALUES ('a:1:1', 'local', 'p', 'a', 1, 1, 'watched', NULL, 1), ('b:1:1', 'local', 'p', 'b', 1, 1, 'watched', NULL, 1);
    DELETE FROM shows WHERE id = 'a';
  `);
  assert.deepEqual(old.prepare("SELECT id FROM episode_marks").all(), [{ id: "b:1:1" }]);
  old.close();
});
