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

const edit = (changes: Record<string, unknown> = {}) => {
  const { showId: _, ...rest } = mark(changes);
  return rest;
};
async function send(method: string, url: string, body: Record<string, unknown>) {
  const response = await fetch(`${baseUrl}${url}`, {
    method,
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  return { status: response.status, body: (await response.json()) as any };
}
const patch = (body: Record<string, unknown>) => send("PATCH", "/api/shows/s", body);
const showRow = () => db.prepare("SELECT * FROM shows WHERE id = 's'").get() as any;
const logged = () =>
  db.prepare("SELECT entityType, entityId FROM sync_operations ORDER BY sequence").all();
const pushShow = async (action: string, id: string, payload: Record<string, unknown>) => {
  const { body } = await send("POST", "/api/sync/push", {
    deviceId: "device",
    cursor: 0,
    operations: [
      {
        operationId: `op-${++sent}`,
        deviceId: "device",
        profileId: PROFILE,
        entityType: "show",
        entityId: id,
        action,
        payload: { id, updatedAt: Date.now(), ...payload },
        createdAt: Date.now(),
      },
    ],
  });
  return body.errors;
};

test("a refused position takes its marks with it", async () => {
  await push(mark({ state: "watched", episodeNumber: 8 }), "s:1:8");
  db.exec("UPDATE shows SET currentEpisode = 6, progressVersion = 5; DELETE FROM sync_operations;");
  const clear = edit({ episodeNumber: 8, state: "cleared", updatedAt: 2000 });
  const back = { currentSeason: 1, currentEpisode: 3, marks: [clear] };
  assert.equal((await patch({ ...back, baseVersions: { progress: 4 } })).status, 409);
  assert.equal((stored()[0] as any).state, "watched");
  assert.deepEqual(logged(), []);

  assert.equal((await patch({ ...back, baseVersions: { progress: 5 } })).status, 200);
  assert.equal((stored()[0] as any).state, "cleared");
  assert.equal(showRow().currentEpisode, 3);
  assert.deepEqual(logged(), [
    { entityType: "show", entityId: "s" },
    { entityType: "episode_mark", entityId: "s:1:8" },
  ]);
});

test("a device's show update carries its marks, refused with its position", async () => {
  await push(mark({ state: "watched", episodeNumber: 8 }), "s:1:8");
  db.exec("UPDATE shows SET currentEpisode = 6, progressVersion = 5; DELETE FROM sync_operations;");
  const clear = edit({ episodeNumber: 8, state: "cleared", updatedAt: 2000 });
  const back = { currentSeason: 1, currentEpisode: 3, marks: [clear] };
  assert.deepEqual(await pushShow("update", "s", { ...back, baseVersions: { progress: 4 } }), [
    { operationId: `op-${sent}`, error: "stale show progress version" },
  ]);
  assert.equal((stored()[0] as any).state, "watched");
  assert.deepEqual(logged(), []);

  assert.deepEqual(await pushShow("update", "s", { ...back, baseVersions: { progress: 5 } }), []);
  assert.equal((stored()[0] as any).state, "cleared");
  assert.equal(showRow().currentEpisode, 3);
  // Devices are sent the show as stored, and each mark as its own row.
  const pulled = (await get("/api/sync/pull?since=0&deviceId=other")).operations;
  assert.deepEqual(
    pulled.map((op: any) => [op.entityType, op.entityId, "marks" in op.payload]),
    [
      ["show", "s", false],
      ["episode_mark", "s:1:8", false],
    ],
  );
});

test("a device's watched mark is watching; a mark that cannot be used refuses the update", async () => {
  const before = showRow();
  assert.deepEqual(
    await pushShow("update", "s", { marks: [edit({ state: "watched", updatedAt: 1001 })] }),
    [],
  );
  assert.ok(showRow().lastWatchedAt > 0);
  assert.equal(showRow().progressVersion, before.progressVersion);

  const errors = await pushShow("update", "s", {
    currentEpisode: 9,
    marks: [edit({ updatedAt: 1002 }), edit({ state: "maybe" })],
  });
  assert.deepEqual(
    errors.map((e: any) => e.error),
    ["invalid show episode marks"],
  );
  assert.equal(showRow().currentEpisode, 0);
  assert.equal((stored()[0] as any).updatedAt, 1001);
});

test("marks alone are stored, and only a watched one is watching", async () => {
  const before = showRow();
  assert.equal((await patch({ marks: [edit()] })).status, 200);
  assert.equal(showRow().lastWatchedAt, before.lastWatchedAt);
  assert.deepEqual(logged(), [{ entityType: "episode_mark", entityId: "s:1:2" }]);
  await patch({ marks: [edit({ state: "watched", updatedAt: 1001 })] });
  assert.ok(showRow().lastWatchedAt > 0);
  assert.equal(showRow().progressVersion, before.progressVersion);

  // An undo of the first thing watched puts back that nothing was.
  await patch({ lastWatchedAt: null, marks: [edit({ state: "cleared", updatedAt: 1002 })] });
  assert.equal(showRow().lastWatchedAt, null);
  await patch({ lastWatchedAt: null, currentSeason: 1, currentEpisode: 0 });
  assert.equal(showRow().lastWatchedAt, null);
});

test("a replayed edit of a mark does not undo a newer one", async () => {
  await patch({ marks: [edit({ updatedAt: 3000 })] });
  const late = await patch({ marks: [edit({ state: "watched", updatedAt: 2000 })] });
  assert.equal(late.body.refusedMarks, 1);
  assert.equal((stored()[0] as any).state, "skipped");
});

test("an edit with a mark that cannot be used, or of no show, stores nothing", async () => {
  const bad = { currentEpisode: 9, marks: [edit(), edit({ state: "maybe" })] };
  assert.equal((await patch(bad)).status, 400);
  assert.equal((await patch({ marks: "x" })).status, 400);
  await send("PATCH", "/api/shows/gone", { marks: [edit()] });
  db.exec("INSERT INTO shows (id, userId, profileId, title) VALUES ('o', 'local', 'other', 'O')");
  await send("PATCH", "/api/shows/o", { marks: [edit()] });
  assert.deepEqual(stored(), []);
  assert.equal(showRow().currentEpisode, 0);
});

// --- Season 0 positions ---

const specials = (id: string) =>
  db
    .prepare(
      "SELECT episodeNumber FROM episode_marks WHERE showId = ? AND seasonNumber = 0 AND state = 'watched' ORDER BY episodeNumber",
    )
    .all(id)
    .map((row: any) => row.episodeNumber);
const positionOf = (id: string) => {
  const row = db.prepare("SELECT * FROM shows WHERE id = ?").get(id) as any;
  return [row.currentSeason, row.currentEpisode];
};

test("a season 0 position becomes marks, however it comes", async () => {
  const zero = { currentSeason: 0, currentEpisode: 2 };
  db.exec("UPDATE shows SET currentSeason = 3, currentEpisode = 5");
  await patch({ ...zero, baseVersions: { progress: 1 } });
  assert.deepEqual(
    [positionOf("s"), specials("s")],
    [
      [3, 5],
      [1, 2],
    ],
  );

  db.exec("DELETE FROM episode_marks");
  assert.deepEqual(await pushShow("update", "s", { ...zero, baseVersions: { progress: 1 } }), []);
  assert.deepEqual(
    [positionOf("s"), specials("s")],
    [
      [3, 5],
      [1, 2],
    ],
  );

  const show = { title: "New", mediaType: "tv", status: "watching", ...zero };
  await send("POST", "/api/shows", { id: "posted", ...show });
  assert.deepEqual(
    [positionOf("posted"), specials("posted")],
    [
      [1, 0],
      [1, 2],
    ],
  );
  assert.deepEqual(await pushShow("create", "pushed", show), []);
  assert.deepEqual(
    [positionOf("pushed"), specials("pushed")],
    [
      [1, 0],
      [1, 2],
    ],
  );
});

test("a backup's season 0 position becomes marks", async () => {
  for (const type of ["full", "complete"]) {
    db.exec("DELETE FROM episode_marks; UPDATE shows SET currentSeason = 0, currentEpisode = 2");
    const { integrityHash: _, ...backup } = await get(`/api/export?type=${type}`);
    const { status, body } = await send("POST", "/api/import", {
      backup: { ...backup, integrityHash: computeIntegrityHash(backup) },
      strategy: "replace",
    });
    assert.equal(status, 200, JSON.stringify(body));
    const { id } = db.prepare("SELECT id FROM shows").get() as any;
    assert.deepEqual(
      [positionOf(id), specials(id)],
      [
        [1, 0],
        [1, 2],
      ],
      type,
    );
  }
});

test("migration 39 converts season 0 positions and no other", () => {
  const old = new Database(":memory:");
  buildBaseSchema(old);
  old.exec(`
    INSERT INTO shows (id, userId, profileId, title, currentSeason, currentEpisode, updatedAt)
    VALUES ('a', 'local', 'p', 'A', 0, 2, 7), ('b', 'local', 'p', 'B', 2, 3, 7);
  `);
  old.pragma("user_version = 38");
  applyMigrations(old, 39);
  assert.deepEqual(
    old.prepare("SELECT id, currentSeason, currentEpisode FROM shows ORDER BY id").all(),
    [
      { id: "a", currentSeason: 1, currentEpisode: 0 },
      { id: "b", currentSeason: 2, currentEpisode: 3 },
    ],
  );
  assert.deepEqual(old.prepare("SELECT id, state, updatedAt FROM episode_marks").all(), [
    { id: "a:0:1", state: "watched", updatedAt: 7 },
    { id: "a:0:2", state: "watched", updatedAt: 7 },
  ]);
  old.close();
});

// --- Going through the specials ---

test("whether the user is going through the specials is a show field that syncs", async () => {
  const watching = () => showRow().watchingSpecials;
  assert.equal(watching(), 0);
  await patch({ watchingSpecials: true });
  assert.equal(watching(), 1);
  assert.equal((await patch({ watchingSpecials: "yes" })).status, 400);

  assert.deepEqual(await pushShow("update", "s", { watchingSpecials: false }), []);
  assert.equal(watching(), 0);
  await pushShow("create", "n", { title: "N", mediaType: "tv", watchingSpecials: true });
  assert.equal(
    (db.prepare("SELECT watchingSpecials FROM shows WHERE id = 'n'").get() as any).watchingSpecials,
    1,
  );

  // Devices are sent it as a flag, as for the show's other flags.
  const { operations } = await get("/api/sync/pull?since=0&deviceId=other");
  const sent = operations.filter((op: any) => op.entityType === "show").at(-1);
  assert.equal(sent.payload.watchingSpecials, true);
});

test("migration 43 adds whether the user is going through the specials, unset", () => {
  const old = new Database(":memory:");
  buildBaseSchema(old);
  old.exec("ALTER TABLE shows DROP COLUMN watchingSpecials");
  old.exec("INSERT INTO shows (id, userId, profileId, title) VALUES ('a', 'local', 'p', 'A')");
  old.pragma("user_version = 42");
  applyMigrations(old, 43);
  assert.deepEqual(old.prepare("SELECT watchingSpecials FROM shows").all(), [
    { watchingSpecials: 0 },
  ]);
  old.close();
});
