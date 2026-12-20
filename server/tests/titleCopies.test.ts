import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

// Two copies of one title in a profile, combined as the second arrives
// (server/services/titleCopies.ts), and the edits that still name the copy
// removed.

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-title-copies-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { insertRecommendation, insertShow } = await import("../rowInserts");
const { combineTitleCopies } = await import("../services/titleCopies");
const { insertRecommender } = await import("../services/recommenders");

const app = express();
app.use(express.json());
for (const name of ["shows", "recommendations", "recommenders", "sync"]) {
  app.use((await import(`../routes/${name}`)).default);
}
const server = await new Promise<import("node:http").Server>((resolve) => {
  const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
});
const baseUrl = `http://127.0.0.1:${(server.address() as import("node:net").AddressInfo).port}`;

const PROFILE = "profile-a";
const SILO = 125988;

test.after(async () => {
  await new Promise<void>((resolve) => server.close(() => resolve()));
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec(
    "DELETE FROM shows; DELETE FROM recommendations; DELETE FROM recommenders; DELETE FROM episode_marks; DELETE FROM sync_operations; DELETE FROM sync_tombstones; DELETE FROM sync_field_edits; DELETE FROM sync_devices; DELETE FROM sync_log_floors; DELETE FROM profiles;",
  );
  db.prepare("INSERT INTO profiles (id, name) VALUES (?, 'A')").run(PROFILE);
});

async function request(
  method: string,
  url: string,
  body?: unknown,
  headers: Record<string, string> = {},
) {
  const response = await fetch(`${baseUrl}${url}`, {
    method,
    headers: { "content-type": "application/json", "x-profile-id": PROFILE, ...headers },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const json = (await response.json()) as Record<string, any>;
  assert.equal(response.status, 200, `${method} ${url}: ${JSON.stringify(json)}`);
  return json;
}

function silo(id: string, fields: Partial<Parameters<typeof insertShow>[0]> = {}) {
  insertShow({
    id,
    profileId: PROFILE,
    title: "Silo",
    mediaType: "tv",
    tmdbId: SILO,
    createdAt: 1000,
    updatedAt: 1000,
    ...fields,
  });
}

let operationNumber = 0;
function op(
  entityType: string,
  entityId: string,
  action: string,
  payload: Record<string, unknown>,
  at = Date.now(),
) {
  operationNumber += 1;
  return {
    operationId: `op-${operationNumber}`,
    deviceId: "phone",
    profileId: PROFILE,
    entityType,
    entityId,
    action,
    payload: { id: entityId, profileId: PROFILE, updatedAt: at, ...payload },
    createdAt: at,
  };
}

const push = (operations: unknown[]) =>
  request("POST", "/api/sync/push", { deviceId: "phone", cursor: 0, operations });

const shows = () =>
  db
    .prepare(
      "SELECT id, title, tmdbId, service, currentSeason, currentEpisode, rating, comments FROM shows WHERE profileId = ? ORDER BY id",
    )
    .all(PROFILE) as Array<Record<string, unknown>>;

const recommenderNames = () =>
  db.prepare("SELECT name FROM recommenders ORDER BY name").pluck().all();

const created = { title: "Silo", mediaType: "tv", tmdbId: SILO, status: "watching" };

test("a device's second copy is combined with everything the push brought for it", async () => {
  silo("server", { currentSeason: 2, currentEpisode: 3, comments: "Theirs", rating: 0 });
  insertRecommender({
    profileId: PROFILE,
    parentKind: "show",
    parentId: "server",
    contactId: null,
    name: "Pat",
  });

  const result = await push([
    op("show", "phone", "create", { ...created, service: "Apple TV+" }),
    op("show", "phone", "update", { rating: 3, comments: "Mine" }),
    op("recommender", "show:phone:name:lee", "create", {
      parentKind: "show",
      parentId: "phone",
      name: "Lee",
      contactId: null,
    }),
  ]);

  assert.deepEqual([result.errors, result.conflicts], [[], []]);
  assert.deepEqual(shows(), [
    {
      id: "server",
      title: "Silo",
      tmdbId: SILO,
      service: "Apple TV+",
      currentSeason: 2,
      currentEpisode: 3,
      rating: 3,
      comments: "Theirs\n\nMine",
    },
  ]);
  assert.deepEqual(recommenderNames(), ["Lee", "Pat"]);
  const snapshot = await request("GET", "/api/sync/snapshot");
  assert.deepEqual(snapshot.mergedCopies, { shows: ["phone"], recommendations: [] });
  // Another device following the log ends with the one copy.
  const { operations } = await request("GET", "/api/sync/pull?deviceId=tablet&since=0");
  const last = new Map(operations.map((o: any) => [`${o.entityType} ${o.entityId}`, o.action]));
  assert.equal(last.get("show phone"), "delete");
  assert.equal(last.get("show server"), "update");
});

test("Find on TMDB that matches a show the profile has is combined, from a device or the web", async () => {
  for (const match of [
    () => push([op("show", "typed", "update", { title: "Silo", tmdbId: SILO })]),
    () => request("PATCH", "/api/shows/typed", { title: "Silo", tmdbId: SILO }),
  ]) {
    db.exec("DELETE FROM shows; DELETE FROM sync_tombstones; DELETE FROM sync_field_edits");
    silo("added");
    silo("typed", { title: "silo", tmdbId: null, currentEpisode: 4, comments: "By hand" });
    await match();
    assert.deepEqual(
      shows().map(({ id, currentEpisode, comments }) => ({ id, currentEpisode, comments })),
      [{ id: "typed", currentEpisode: 4, comments: "By hand" }],
    );
  }
});

test("edits of a removed copy go to the one kept", async () => {
  silo("kept", { currentSeason: 1, currentEpisode: 5, progressVersion: 4, comments: "Ours" });
  silo("gone", { currentEpisode: 1 });
  combineTitleCopies(PROFILE);

  const result = await push([
    // Behind the kept copy, though based on the version it happens to be at.
    op("show", "gone", "update", {
      currentSeason: 1,
      currentEpisode: 2,
      baseVersions: { progress: 4 },
    }),
    op("show", "gone", "update", { rating: 2, comments: "Added" }),
    // Undoing Find on TMDB.
    op("show", "gone", "update", { title: "typed", tmdbId: null }),
    op("episode_mark", "gone:1:7", "create", {
      id: "gone:1:7",
      showId: "gone",
      seasonNumber: 1,
      episodeNumber: 7,
      state: "skipped",
    }),
    op("recommender", "show:gone:name:lee", "create", {
      parentKind: "show",
      parentId: "gone",
      name: "Lee",
      contactId: null,
    }),
    op("show", "gone", "delete", {}),
  ]);

  assert.deepEqual(result.conflicts, []);
  assert.deepEqual(
    result.errors.map((error: any) => error.error),
    ["stale show progress version"],
  );
  const [show, ...others] = shows();
  assert.equal(others.length, 0);
  assert.equal(show.id, "kept");
  assert.equal(show.tmdbId, SILO);
  assert.equal(show.title, "Silo");
  assert.equal(show.currentEpisode, 5);
  assert.equal(show.rating, 2);
  assert.equal(show.comments, "Ours\n\nAdded");
  assert.deepEqual(db.prepare("SELECT id FROM episode_marks").pluck().all(), ["kept:1:7"]);
  assert.deepEqual(recommenderNames(), ["Lee"]);

  await push([
    op("show", "gone", "update", {
      currentSeason: 1,
      currentEpisode: 6,
      baseVersions: { progress: 1 },
    }),
  ]);
  assert.equal(shows()[0].currentEpisode, 6);
  // No logged change but the delete names the removed copy, or a device would
  // list it again.
  const stray = db
    .prepare(
      "SELECT COUNT(*) FROM sync_operations WHERE entityId LIKE '%gone%' AND action != 'delete'",
    )
    .pluck()
    .get();
  assert.equal(stray, 0);
});

test("a rating changed on the removed copy before it was combined is not lost", async () => {
  silo("kept", { currentEpisode: 5 });
  silo("gone", { rating: 1 });
  const editedAt = Date.now() - 60_000;
  combineTitleCopies(PROFILE);
  await push([op("show", "gone", "update", { rating: 3 }, editedAt)]);
  assert.equal(shows()[0].rating, 3);
});

test("a show added on the web while another device added it keeps its queued edits", async () => {
  silo("phone", { currentSeason: 2, currentEpisode: 1 });
  const queued = { "x-mytv-edited-at": String(Date.now() - 60_000) };
  await request("POST", "/api/shows", { id: "web", ...created });
  await request("PATCH", "/api/shows/web", { rating: 2, comments: "From the web" }, queued);
  await request("PUT", "/api/recommenders/show/web", {
    recommenders: [{ contactId: null, name: "Lee" }],
  });
  // The first send arriving again.
  await request("POST", "/api/shows", { id: "web", ...created });
  await request("DELETE", "/api/shows/web");
  assert.deepEqual(
    shows().map(({ id, currentSeason, rating, comments }) => ({
      id,
      currentSeason,
      rating,
      comments,
    })),
    [{ id: "phone", currentSeason: 2, rating: 2, comments: "From the web" }],
  );
  assert.deepEqual(recommenderNames(), ["Lee"]);
});

test("copies of a recommendation are combined, and accepting the removed one accepts it", async () => {
  const rec = { profileId: PROFILE, title: "Silo", mediaType: "tv", tmdbId: SILO } as const;
  insertRecommendation({ ...rec, id: "rec-1", notes: "Pat loved it", createdAt: 1000 });
  await push([
    op("recommendation", "rec-2", "create", { ...created, notes: "Lee too" }),
    op("recommender", "recommendation:rec-2:name:lee", "create", {
      parentKind: "recommendation",
      parentId: "rec-2",
      name: "Lee",
      contactId: null,
    }),
  ]);
  assert.deepEqual(db.prepare("SELECT id, notes FROM recommendations").all(), [
    { id: "rec-1", notes: "Pat loved it\n\nLee too" },
  ]);
  assert.deepEqual(recommenderNames(), ["Lee"]);

  db.prepare("UPDATE recommendations SET tmdbId = NULL").run();
  await request("POST", "/api/recommendations/rec-2/accept", { id: "show-1", service: null });
  assert.equal(shows()[0].comments, "Pat loved it\n\nLee too");
  assert.equal(db.prepare("SELECT COUNT(*) FROM recommendations").pluck().get(), 0);
});

test("the kept copy is remembered once the log is purged, until it is deleted", async () => {
  silo("kept", { currentEpisode: 5 });
  silo("middle", { currentEpisode: 2 });
  silo("gone");
  combineTitleCopies(PROFILE);
  silo("furthest", { currentEpisode: 9 });
  combineTitleCopies(PROFILE);
  const { latestSequence } = await request("GET", "/api/sync/pull?deviceId=phone&since=0");
  await request("PATCH", "/api/sync/devices/phone/cursor", { cursor: latestSequence });
  assert.equal(db.prepare("SELECT COUNT(*) FROM sync_operations").pluck().get(), 0);

  await request("PATCH", "/api/shows/gone", { rating: 2 });
  assert.deepEqual(
    shows().map(({ id, rating }) => ({ id, rating })),
    [{ id: "furthest", rating: 2 }],
  );

  await request("DELETE", "/api/shows/furthest");
  const snapshot = await request("GET", "/api/sync/snapshot");
  assert.deepEqual(snapshot.mergedCopies, { shows: [], recommendations: [] });
});
