import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

// Combining duplicate sources and shows at startup (server/services/duplicateRepair.ts).

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-duplicate-repair-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { insertShow, insertSource } = await import("../rowInserts");
const { insertRecommender } = await import("../services/recommenders");
const { repairDuplicates } = await import("../services/duplicateRepair");

const PROFILE = "profile-a";
const OTHER = "profile-b";
const HOUSEHOLD = "__household__";

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec(
    "DELETE FROM shows; DELETE FROM sources; DELETE FROM recommenders; DELETE FROM episode_marks; DELETE FROM sync_operations; DELETE FROM sync_tombstones; DELETE FROM sync_field_edits;",
  );
});

function source(
  scopeId: string,
  id: string,
  name: string,
  updatedAt: number,
  links: { alias?: string; providedBy?: string } = {},
) {
  insertSource({
    id,
    profileId: scopeId,
    name,
    type: "streaming",
    isActive: 1,
    aliasForSourceId: links.alias ?? null,
    providedBySourceId: links.providedBy ?? null,
    updatedAt,
  });
}

function sources(scopeId: string) {
  return db
    .prepare(
      "SELECT id, name, aliasForSourceId, providedBySourceId FROM sources WHERE profileId = ? ORDER BY id",
    )
    .all(scopeId) as Array<{
    id: string;
    name: string;
    aliasForSourceId: string | null;
    providedBySourceId: string | null;
  }>;
}

function operations() {
  return db
    .prepare("SELECT profileId, entityType, entityId, action, payload FROM sync_operations")
    .all() as Array<{
    profileId: string;
    entityType: string;
    entityId: string;
    action: string;
    payload: string;
  }>;
}

test("keeps one source per name in each list, the one changed last", () => {
  source(PROFILE, "fubo-old", "fuboTV", 1000);
  source(PROFILE, "fubo-new", " FUBOTV ", 2000);
  source(PROFILE, "amc", "AMC", 1000, { providedBy: "fubo-old" });
  source(HOUSEHOLD, "h-fubo-1", "fuboTV", 3000);
  source(HOUSEHOLD, "h-fubo-2", "fuboTV", 3000);
  source(OTHER, "other-fubo", "fuboTV", 1000);

  const result = repairDuplicates();

  assert.equal(result.sources, 2);
  assert.deepEqual(
    sources(PROFILE).map((row) => row.id),
    ["amc", "fubo-new"],
  );
  // The link to the removed copy follows the name to the copy kept.
  assert.equal(sources(PROFILE).find((row) => row.id === "amc")?.providedBySourceId, "fubo-new");
  assert.equal(sources(HOUSEHOLD).length, 1);
  assert.equal(sources(OTHER).length, 1);

  const ops = operations();
  const deleted = ops.filter((op) => op.action === "delete").map((op) => op.entityId);
  assert.equal(deleted.length, 2);
  assert.ok(deleted.includes("fubo-old"));
  const relinked = ops.find((op) => op.action === "update" && op.entityId === "amc");
  assert.equal(JSON.parse(relinked!.payload).providedBySourceId, "fubo-new");
  const tombstones = db.prepare("SELECT entityId FROM sync_tombstones").all();
  assert.equal(tombstones.length, 2);
});

test("drops a link that would point a source at itself", () => {
  source(PROFILE, "max-old", "Max", 1000);
  source(PROFILE, "max-new", "Max", 2000, { alias: "max-old" });

  repairDuplicates();

  assert.deepEqual(sources(PROFILE), [
    { id: "max-new", name: "Max", aliasForSourceId: null, providedBySourceId: null },
  ]);
});

function show(id: string, fields: Partial<Parameters<typeof insertShow>[0]> = {}) {
  insertShow({
    id,
    profileId: PROFILE,
    title: "Silo",
    mediaType: "tv",
    tmdbId: 125988,
    updatedAt: 1000,
    ...fields,
  });
}

function shows(profileId = PROFILE) {
  return db
    .prepare(
      "SELECT id, currentSeason, currentEpisode, rating, comments, suggestToOthers, lastWatchedAt FROM shows WHERE profileId = ? ORDER BY id",
    )
    .all(profileId) as Array<Record<string, unknown>>;
}

test("keeps the copy of a show furthest along, though another was watched later", () => {
  show("behind", {
    currentSeason: 3,
    currentEpisode: 1,
    lastWatchedAt: 5000,
    updatedAt: 5000,
    rating: 2,
    comments: "Gripping",
    suggestToOthers: 1,
  });
  show("ahead", { currentSeason: 3, currentEpisode: 2, lastWatchedAt: 4000, updatedAt: 4000 });
  db.prepare(
    "INSERT INTO episode_marks (id, profileId, showId, seasonNumber, episodeNumber, state, updatedAt) VALUES ('ahead-mark', ?, 'ahead', 3, 4, 'watched', 4000)",
  ).run(PROFILE);
  insertRecommender({
    profileId: PROFILE,
    parentKind: "show",
    parentId: "behind",
    contactId: null,
    name: "Pat",
  });

  const result = repairDuplicates();

  assert.equal(result.shows, 1);
  // Its progress and watch time stay; the title's rating, notes and
  // suggestion come from the other copy, which had them.
  assert.deepEqual(shows(), [
    {
      id: "ahead",
      currentSeason: 3,
      currentEpisode: 2,
      rating: 2,
      comments: "Gripping",
      suggestToOthers: 1,
      lastWatchedAt: 4000,
    },
  ]);
  const marks = db.prepare("SELECT showId FROM episode_marks").all();
  assert.deepEqual(marks, [{ showId: "ahead" }]);
  const recommenders = db.prepare("SELECT parentId, name FROM recommenders").all();
  assert.deepEqual(recommenders, [{ parentId: "ahead", name: "Pat" }]);

  const ops = operations();
  assert.ok(ops.some((op) => op.action === "delete" && op.entityId === "behind"));
  const update = ops.find((op) => op.action === "update" && op.entityId === "ahead");
  assert.equal(JSON.parse(update!.payload).rating, 2);
  assert.ok(ops.some((op) => op.entityType === "recommender" && op.action === "create"));
});

test("keeps the rating of the copy kept, and the notes of both", () => {
  show("behind", { currentEpisode: 1, rating: 1, comments: "Theirs" });
  show("ahead", { currentEpisode: 5, rating: 3, comments: "Mine" });

  repairDuplicates();

  assert.deepEqual(
    shows().map(({ id, rating, comments }) => ({ id, rating, comments })),
    [{ id: "ahead", rating: 3, comments: "Mine\n\nTheirs" }],
  );
  // Run again, there is nothing to combine.
  db.exec("DELETE FROM sync_operations");
  repairDuplicates();
  assert.equal(operations().length, 0);
});

test("leaves apart what is not one title", () => {
  show("tv");
  show("movie", { mediaType: "movie" });
  show("typed-1", { tmdbId: null });
  show("typed-2", { tmdbId: null });
  insertShow({ id: "theirs", profileId: OTHER, title: "Silo", mediaType: "tv", tmdbId: 125988 });

  assert.deepEqual(repairDuplicates(), { sources: 0, shows: 0, recommendations: 0 });
  assert.equal(shows().length, 4);
  assert.equal(shows(OTHER).length, 1);
  assert.equal(operations().length, 0);
});
