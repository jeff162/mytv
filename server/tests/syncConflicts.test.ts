import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

// Pushed changes that collide with one made elsewhere (ADR-022): which ones
// the server refuses, the row it answers with, and what becomes of the
// row's other changes in the push. Flutter's side is sync_collisions_test.dart.

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-sync-conflicts-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { insertRecommendation, insertShow, insertSource } = await import("../rowInserts");

const app = express();
app.use(express.json());
app.use((await import("../routes/sync")).default);
const server = await new Promise<import("node:http").Server>((resolve) => {
  const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
});
const baseUrl = `http://127.0.0.1:${(server.address() as import("node:net").AddressInfo).port}`;

const PROFILE = "profile-a";
const headers = { "content-type": "application/json", "x-profile-id": PROFILE };

test.after(async () => {
  await new Promise<void>((resolve) => server.close(() => resolve()));
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec(
    "DELETE FROM shows; DELETE FROM recommendations; DELETE FROM contacts; DELETE FROM sources; DELETE FROM sync_operations; DELETE FROM sync_tombstones; DELETE FROM sync_field_edits; DELETE FROM sync_devices; DELETE FROM profiles;",
  );
  db.prepare("INSERT INTO profiles (id, name) VALUES (?, 'A')").run(PROFILE);
});

interface Op {
  operationId: string;
  entityType: string;
  entityId: string;
  action: string;
  payload: Record<string, unknown>;
}

let made = 0;
// Each made a moment after the one before it, all after the rows here.
function op(
  entityType: string,
  entityId: string,
  action: string,
  payload: Record<string, unknown> = {},
  createdAt = 3000 + made,
): Op {
  made += 1;
  return {
    operationId: `op-${made}`,
    entityType,
    entityId,
    action,
    payload: { id: entityId, updatedAt: createdAt, ...payload },
    ...{ deviceId: "phone", profileId: PROFILE, createdAt },
  };
}

interface PushAnswer {
  applied: number;
  errors: Array<{ operationId: string; error: string }>;
  conflicts: Array<{ operationId: string; row: Record<string, unknown> | null }>;
}

async function push(operations: Op[]): Promise<PushAnswer> {
  const response = await fetch(`${baseUrl}/api/sync/push`, {
    method: "POST",
    headers,
    body: JSON.stringify({ deviceId: "phone", cursor: 0, operations }),
  });
  assert.equal(response.status, 200);
  return (await response.json()) as PushAnswer;
}

async function snapshot(): Promise<Record<string, Array<Record<string, unknown>>>> {
  const response = await fetch(`${baseUrl}/api/sync/snapshot`, { headers });
  return (await response.json()) as Record<string, Array<Record<string, unknown>>>;
}

const ids = (operations: Op[]) => operations.map((operation) => operation.operationId);
const refused = (answer: PushAnswer) => answer.conflicts.map((conflict) => conflict.operationId);

function netflix(fields: Partial<Parameters<typeof insertSource>[0]> = {}) {
  insertSource({
    id: "src",
    profileId: PROFILE,
    name: "Netflix",
    type: "streaming",
    updatedAt: 1000,
    ...fields,
  });
}

const sourceRow = () =>
  db.prepare("SELECT name, isActive, detailsVersion FROM sources WHERE id = 'src'").get();

test("a delete of a row edited since comes back with the row as the snapshot has it", async () => {
  const row = { profileId: PROFILE, title: "Silo", mediaType: "tv" as const, tmdbId: 7 };
  insertShow({ ...row, id: "show", rating: 2, createdAt: 1000, updatedAt: 9000 });
  insertRecommendation({ ...row, id: "rec", tmdbId: 8, createdAt: 1000, updatedAt: 9000 });
  db.prepare(
    "INSERT INTO contacts (id, profileId, name, updatedAt) VALUES ('contact', ?, 'Pat', 9000)",
  ).run(PROFILE);
  netflix({ updatedAt: 9000 });

  const deletes = [
    op("show", "show", "delete"),
    op("source", "src", "delete"),
    op("recommendation", "rec", "delete"),
    op("contact", "contact", "delete"),
  ];
  const answer = await push(deletes);

  const { shows, sources, recommendations, contacts } = await snapshot();
  assert.deepEqual(
    answer.conflicts.map(({ operationId, row: sent }) => [operationId, sent]),
    ids(deletes).map((id, index) => [
      id,
      [shows[0], sources[0], recommendations[0], contacts[0]][index],
    ]),
  );
});

test("an update of a row that is gone collides, with or without its tombstone", async () => {
  db.prepare(
    "INSERT INTO sync_tombstones (profileId, entityType, entityId, deletedAt) VALUES (?, 'show', 'show', 2000)",
  ).run(PROFILE);
  const updates = [
    // Made after the delete, by a device that had not heard of it.
    op("show", "show", "update", { rating: 2 }),
    op("show", "long-gone", "update", { rating: 2 }),
    op("source", "src", "update", { name: "Max", baseVersions: { details: 1 } }),
    op("recommendation", "rec", "update", { notes: "Soon" }),
    op("contact", "contact", "update", { name: "Lee" }),
  ];
  const answer = await push(updates);
  assert.deepEqual(refused(answer), ids(updates));
  assert.deepEqual(new Set(answer.conflicts.map(({ row }) => row)), new Set([null]));
  assert.deepEqual(db.prepare("SELECT * FROM sync_operations").all(), []);
});

test("later changes to a row wait with the one that collided", async () => {
  netflix({ name: "Netflix Basic", detailsVersion: 2 });
  const edits = [
    op("source", "src", "update", { name: "Netflix HD", baseVersions: { details: 1 } }),
    // Its version happens to match, but it builds on the rename before it.
    op("source", "src", "update", { name: "Netflix 4K", baseVersions: { details: 2 } }),
    op("source", "src", "update", { isActive: false, baseVersions: { availability: 1 } }),
  ];
  const answer = await push(edits);
  assert.deepEqual(refused(answer), ids(edits));
  assert.deepEqual(
    answer.conflicts.map(({ row }) => row?.name),
    ["Netflix Basic", "Netflix Basic", "Netflix Basic"],
  );
  assert.deepEqual(sourceRow(), { name: "Netflix Basic", isActive: 1, detailsVersion: 2 });
});

test("two edits of a source in a row, or one already made elsewhere, do not collide", async () => {
  netflix();
  const inARow = await push([
    op("source", "src", "update", { name: "Netflix HD", baseVersions: { details: 1 } }),
    op("source", "src", "update", { name: "Netflix 4K", baseVersions: { details: 2 } }),
  ]);
  assert.deepEqual([inARow.applied, inARow.conflicts], [2, []]);
  assert.deepEqual(sourceRow(), { name: "Netflix 4K", isActive: 1, detailsVersion: 3 });

  // Based on the old name's version, it asks for what is already there, and
  // the part nobody else changed applies.
  const same = await push([
    op("source", "src", "update", {
      name: "Netflix 4K",
      isActive: false,
      baseVersions: { details: 1, availability: 1 },
    }),
  ]);
  assert.deepEqual([same.applied, same.conflicts], [1, []]);
  assert.deepEqual(sourceRow(), { name: "Netflix 4K", isActive: 0, detailsVersion: 3 });
});

test("a create replaces the edits refused before it because the row was gone", async () => {
  // A device puts a profile deleted on the server back, or a user undoes a
  // delete: the create is queued after edits of the same row.
  const answer = await push([
    op("show", "show", "update", { rating: 1 }),
    op("show", "show", "create", { title: "Silo", mediaType: "tv", rating: 2 }),
    op("show", "show", "update", { comments: "Mine" }),
  ]);
  assert.deepEqual([answer.errors, answer.conflicts], [[], []]);
  assert.deepEqual(db.prepare("SELECT rating, comments FROM shows").all(), [
    { rating: 2, comments: "Mine" },
  ]);
});

test("edits of a row whose create was refused are refused with it, not as edits of a deleted row", async () => {
  netflix();
  const operations = [
    op("source", "second", "create", { name: "Netflix", type: "streaming" }),
    op("source", "second", "update", { isActive: false, baseVersions: { availability: 1 } }),
  ];
  const answer = await push(operations);
  assert.deepEqual(answer.conflicts, []);
  assert.deepEqual(
    answer.errors,
    ids(operations).map((operationId) => ({ operationId, error: "duplicate source name" })),
  );
});

// RAISE(FAIL) leaves the row the trigger fired on in place, so only the
// savepoint takes it out. A friend, because a show's insert has a savepoint of
// its own.
test("a change the database refuses fails alone, and leaves nothing behind", async (t) => {
  db.exec(`
    CREATE TEMP TRIGGER refuse_friend AFTER INSERT ON main.contacts WHEN NEW.id = 'bad'
    BEGIN SELECT RAISE(FAIL, 'refused'); END;
  `);
  t.after(() => db.exec("DROP TRIGGER refuse_friend"));
  const [before, bad, after] = ["before", "bad", "after"].map((id) =>
    op("contact", id, "create", { name: id }),
  );

  const answer = await push([before, bad, after]);

  assert.deepEqual(
    answer.errors.map((error) => error.operationId),
    [bad.operationId],
  );
  assert.equal(answer.applied, 2);
  const friends = db.prepare("SELECT id FROM contacts ORDER BY id").pluck().all();
  assert.deepEqual(friends, ["after", "before"]);
  const logged = db.prepare("SELECT operationId FROM sync_operations ORDER BY sequence").pluck();
  assert.deepEqual(logged.all(), ids([before, after]));
});

test("a database failure that is not the change's fault fails the push, so the device keeps it", async (t) => {
  db.function("disk_full", () => {
    throw Object.assign(new Error("database or disk is full"), { code: "SQLITE_FULL" });
  });
  db.exec(`
    CREATE TEMP TRIGGER fill_disk AFTER INSERT ON main.shows WHEN NEW.id = 'late'
    BEGIN SELECT disk_full(); END;
  `);
  t.after(() => db.exec("DROP TRIGGER fill_disk"));
  const operations = ["early", "late"].map((id, index) =>
    op("show", id, "create", { title: id, mediaType: "tv", tmdbId: index + 1, status: "watching" }),
  );

  const response = await fetch(`${baseUrl}/api/sync/push`, {
    method: "POST",
    headers,
    body: JSON.stringify({ deviceId: "phone", cursor: 0, operations }),
  });

  assert.equal(response.status, 500);
  assert.equal(db.prepare("SELECT count(*) FROM shows").pluck().get(), 0);
  assert.equal(db.prepare("SELECT count(*) FROM sync_operations").pluck().get(), 0);
});
