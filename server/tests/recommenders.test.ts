import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-recommenders-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { default: Database } = await import("better-sqlite3");
const { db } = await import("../db");
const { applyMigrations, buildBaseSchema } = await import("../../database-migrations");
const { upgradeBackupFormat } = await import("../backupFormat");
const { recommenderId } = await import("../../src/lib/recommenders");
const recommendationsRoutes = (await import("../routes/recommendations")).default;
const syncRoutes = (await import("../routes/sync")).default;
const dataIORoutes = (await import("../routes/dataIO")).default;

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

// Requests without x-profile-id act as `primary-user`.
const PROFILE = "primary-user";
db.prepare(
  "INSERT INTO profiles (id, name, shareSecret) VALUES ('primary-user', 'Primary', 'PRIMARY1')",
).run();

type Row = Record<string, unknown>;
const rows = (sql: string, ...params: unknown[]) => db.prepare(sql).all(...params) as Row[];

function insertShow(id: string, title = id) {
  db.prepare("INSERT INTO shows (id, userId, profileId, title) VALUES (?, 'local', ?, ?)").run(
    id,
    PROFILE,
    title,
  );
}
function insertRecommendation(id: string, title = id) {
  db.prepare(
    "INSERT INTO recommendations (id, userId, profileId, title) VALUES (?, 'local', ?, ?)",
  ).run(id, PROFILE, title);
}
function insertContact(id: string, name: string) {
  db.prepare("INSERT INTO contacts (id, userId, profileId, name) VALUES (?, 'local', ?, ?)").run(
    id,
    PROFILE,
    name,
  );
}
function insertRecommenderRow(
  parentKind: "show" | "recommendation",
  parentId: string,
  contactId: string | null,
  name: string,
) {
  db.prepare(
    `INSERT INTO recommenders (id, userId, profileId, parentKind, parentId, contactId, name, createdAt)
     VALUES (?, 'local', ?, ?, ?, ?, ?, 1)`,
  ).run(
    recommenderId(parentKind, parentId, contactId, name),
    PROFILE,
    parentKind,
    parentId,
    contactId,
    name,
  );
}

async function startApp(routes: Array<express.Router>) {
  const app = express();
  app.use(express.json({ limit: "50mb" }));
  routes.forEach((route) => app.use(route));
  const server = await new Promise<import("node:http").Server>((resolve) => {
    const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
  });
  const address = server.address();
  if (!address || typeof address === "string") throw new Error("Expected server address");
  return { server, baseUrl: `http://127.0.0.1:${address.port}` };
}

test("ids follow the shared fixture", () => {
  const fixture = JSON.parse(
    fs.readFileSync(new URL("../../test/fixtures/recommender-ids.json", import.meta.url), "utf8"),
  ) as {
    cases: Array<{
      parentKind: "show" | "recommendation";
      parentId: string;
      contactId: string | null;
      name: string;
      id: string;
    }>;
  };
  for (const c of fixture.cases) {
    assert.equal(recommenderId(c.parentKind, c.parentId, c.contactId, c.name), c.id);
  }
});

// A schema-32 database with the two old link tables.
function buildVersion32Database() {
  const old = new Database(":memory:");
  buildBaseSchema(old);
  old.exec(`
    DROP TRIGGER recommenders_show_deleted;
    DROP TRIGGER recommenders_recommendation_deleted;
    DROP TRIGGER recommenders_contact_deleted;
    DROP TRIGGER recommenders_contact_renamed;
    DROP TRIGGER recommenders_contact_stored;
    DROP TABLE recommenders;
    CREATE TABLE show_recommenders (showId TEXT NOT NULL, contactId TEXT NOT NULL, PRIMARY KEY (showId, contactId));
    CREATE TABLE recommendation_recommenders (recommendationId TEXT NOT NULL, contactId TEXT NOT NULL, PRIMARY KEY (recommendationId, contactId));
    INSERT INTO shows (id, userId, profileId, title) VALUES ('s1', 'local', 'p', 'Severance');
    INSERT INTO recommendations (id, userId, profileId, title) VALUES ('r1', 'local', 'p', 'Shogun');
    INSERT INTO contacts (id, userId, profileId, name) VALUES ('c1', 'local', 'p', 'Sid'), ('other', 'local', 'q', 'Pat');
    INSERT INTO show_recommenders VALUES ('s1', 'c1'), ('gone-show', 'c1'), ('s1', 'gone-contact'), ('s1', 'other');
    INSERT INTO recommendation_recommenders VALUES ('r1', 'c1'), ('r1', 'sender-profile-id');
  `);
  old.pragma("user_version = 32");
  return old;
}

test("migration 33 moves links that point at a show or recommendation and a friend, and drops the rest", () => {
  const upgraded = buildVersion32Database();
  applyMigrations(upgraded, 33);
  assert.deepEqual(
    upgraded
      .prepare(
        "SELECT id, profileId, parentKind, parentId, contactId, name FROM recommenders ORDER BY id",
      )
      .all(),
    [
      {
        id: "recommendation:r1:contact:c1",
        profileId: "p",
        parentKind: "recommendation",
        parentId: "r1",
        contactId: "c1",
        name: "Sid",
      },
      {
        id: "show:s1:contact:c1",
        profileId: "p",
        parentKind: "show",
        parentId: "s1",
        contactId: "c1",
        name: "Sid",
      },
    ],
  );
  // The migration writes the ids the clients derive.
  for (const row of upgraded.prepare("SELECT * FROM recommenders").all() as Row[]) {
    assert.equal(
      row.id,
      recommenderId(row.parentKind as "show", row.parentId as string, row.contactId as string, ""),
    );
  }
  const tables = (
    upgraded.prepare("SELECT name FROM sqlite_master WHERE type = 'table'").all() as Row[]
  ).map((t) => t.name);
  assert.ok(!tables.includes("show_recommenders"));
  assert.ok(!tables.includes("recommendation_recommenders"));

  // The triggers came with it.
  upgraded.exec("DELETE FROM shows WHERE id = 's1'");
  assert.deepEqual(upgraded.prepare("SELECT parentId FROM recommenders").all(), [
    { parentId: "r1" },
  ]);
});

test("rows follow their parent's delete and their friend's rename and delete", () => {
  insertShow("t-show");
  insertRecommendation("t-rec");
  insertContact("t-alice", "Alice");
  insertRecommenderRow("show", "t-show", "t-alice", "Alice");
  insertRecommenderRow("show", "t-show", null, "Uncle Bob");
  insertRecommenderRow("recommendation", "t-rec", "t-alice", "Alice");
  const ofParents = () =>
    rows(
      "SELECT id, parentId, contactId, name FROM recommenders WHERE parentId IN ('t-show', 't-rec') ORDER BY id",
    );

  db.prepare("UPDATE contacts SET name = 'Alice B' WHERE id = 't-alice'").run();
  assert.deepEqual(
    ofParents().map((r) => r.name),
    ["Alice B", "Alice B", "Uncle Bob"],
  );

  // The friend goes; the rows keep the name, and their ids.
  db.prepare("DELETE FROM contacts WHERE id = 't-alice'").run();
  assert.deepEqual(ofParents(), [
    {
      id: "recommendation:t-rec:contact:t-alice",
      parentId: "t-rec",
      contactId: null,
      name: "Alice B",
    },
    { id: "show:t-show:contact:t-alice", parentId: "t-show", contactId: null, name: "Alice B" },
    { id: "show:t-show:name:uncle bob", parentId: "t-show", contactId: null, name: "Uncle Bob" },
  ]);

  db.prepare("DELETE FROM shows WHERE id = 't-show'").run();
  db.prepare("DELETE FROM recommendations WHERE id = 't-rec'").run();
  assert.deepEqual(ofParents(), []);
});

test("sync push creates and deletes rows, and refuses one whose parent is gone", async () => {
  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    insertShow("sync-show");
    insertContact("sync-sid", "Sid");
    const now = Date.now();
    let n = 0;
    const push = async (operations: Array<Row>) => {
      const response = await fetch(`${baseUrl}/api/sync/push`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          deviceId: "phone-1",
          operations: operations.map((op) => ({
            operationId: `rec-op-${++n}`,
            deviceId: "phone-1",
            profileId: PROFILE,
            entityType: "recommender",
            createdAt: now + n,
            ...op,
          })),
        }),
      });
      assert.equal(response.status, 200);
      return (await response.json()) as { errors: Array<{ operationId: string; error: string }> };
    };
    const linked = recommenderId("show", "sync-show", "sync-sid", "Sid");
    const named = recommenderId("show", "sync-show", null, "Pat");
    const create = (id: string, payload: Row) => ({
      entityId: id,
      action: "create",
      payload: { id, profileId: PROFILE, parentKind: "show", parentId: "sync-show", ...payload },
    });

    // The device's copy of the friend's name is old; the row takes the
    // current one. A second device's create of the same row changes nothing.
    let result = await push([
      create(linked, { contactId: "sync-sid", name: "Sidney", createdAt: now }),
      create(linked, { contactId: "sync-sid", name: "Sid", createdAt: now + 50 }),
      // A friend this profile does not have is not linked.
      create(named, { contactId: "someone-elses", name: "Pat", createdAt: now }),
    ]);
    assert.deepEqual(result.errors, []);
    assert.deepEqual(
      rows(
        "SELECT id, contactId, name, createdAt FROM recommenders WHERE parentId = 'sync-show' ORDER BY id",
      ),
      [
        { id: linked, contactId: "sync-sid", name: "Sid", createdAt: now },
        { id: named, contactId: null, name: "Pat", createdAt: now },
      ],
    );
    // Other devices pull the row as stored.
    const logged = rows(
      "SELECT payload FROM sync_operations WHERE entityType = 'recommender' AND entityId = ? ORDER BY sequence LIMIT 1",
      linked,
    );
    assert.equal(JSON.parse(logged[0].payload as string).name, "Sid");

    // A row for a show deleted elsewhere is refused, and not logged for
    // other devices.
    const orphan = recommenderId("show", "deleted-show", null, "Pat");
    result = await push([create(orphan, { parentId: "deleted-show", name: "Pat" })]);
    assert.equal(result.errors.length, 1);
    assert.match(result.errors[0].error, /^stale recommender create/);
    assert.deepEqual(rows("SELECT id FROM recommenders WHERE id = ?", orphan), []);
    assert.deepEqual(rows("SELECT 1 FROM sync_operations WHERE entityId = ?", orphan), []);

    // A delete removes it; the device's create from before the delete,
    // arriving late, is refused.
    result = await push([{ entityId: named, action: "delete", payload: { id: named } }]);
    assert.deepEqual(result.errors, []);
    assert.deepEqual(rows("SELECT id FROM recommenders WHERE id = ?", named), []);
    result = await push([{ ...create(named, { name: "Pat" }), createdAt: now - 1000 }]);
    assert.equal(result.errors.length, 1);
    assert.deepEqual(rows("SELECT id FROM recommenders WHERE id = ?", named), []);

    const snapshot = (await (await fetch(`${baseUrl}/api/sync/snapshot`)).json()) as {
      recommenders: Row[];
    };
    assert.deepEqual(
      snapshot.recommenders.filter((r) => r.parentId === "sync-show"),
      [
        {
          id: linked,
          profileId: PROFILE,
          parentKind: "show",
          parentId: "sync-show",
          contactId: "sync-sid",
          name: "Sid",
          createdAt: now,
        },
      ],
    );
  } finally {
    server.close();
  }
});

test("Accept carries the recommendation's recommenders to the new show", async () => {
  const { server, baseUrl } = await startApp([recommendationsRoutes]);
  try {
    insertRecommendation("accept-rec", "Andor");
    insertContact("accept-sid", "Sid");
    insertRecommenderRow("recommendation", "accept-rec", "accept-sid", "Sid");
    insertRecommenderRow("recommendation", "accept-rec", null, "Uncle Bob");

    const response = await fetch(`${baseUrl}/api/recommendations/accept-rec/accept`, {
      method: "POST",
    });
    assert.equal(response.status, 200);
    const { showId } = (await response.json()) as { showId: string };

    assert.deepEqual(
      rows(
        "SELECT id, parentKind, parentId, contactId, name FROM recommenders WHERE parentId IN ('accept-rec', ?) ORDER BY name",
        showId,
      ),
      [
        {
          id: recommenderId("show", showId, "accept-sid", "Sid"),
          parentKind: "show",
          parentId: showId,
          contactId: "accept-sid",
          name: "Sid",
        },
        {
          id: recommenderId("show", showId, null, "Uncle Bob"),
          parentKind: "show",
          parentId: showId,
          contactId: null,
          name: "Uncle Bob",
        },
      ],
    );
    // Logged so a device pulls the show, then its rows, then the delete.
    const logged = rows(
      "SELECT entityType, action FROM sync_operations WHERE requestUrl LIKE '%accept-rec%' AND entityType != 'source' ORDER BY sequence",
    );
    assert.deepEqual(logged, [
      { entityType: "show", action: "create" },
      { entityType: "recommender", action: "create" },
      { entityType: "recommender", action: "create" },
      { entityType: "recommendation", action: "delete" },
    ]);
  } finally {
    server.close();
  }
});

test("a format 4 full backup's link tables become recommender rows", () => {
  const result = upgradeBackupFormat({
    type: "mytv-backup-full",
    backupFormat: 4,
    exportedAt: 1234,
    shows: [{ id: "s1", userId: "local", profileId: "p" }],
    recommendations: [{ id: "r1", userId: "local", profileId: "p" }],
    contacts: [
      { id: "c1", profileId: "p", name: "Sid" },
      { id: "c2", profileId: "q", name: "Pat" },
    ],
    showRecommenders: [
      { showId: "s1", contactId: "c1" },
      { showId: "gone", contactId: "c1" },
      { showId: "s1", contactId: "c2" },
    ],
    recommendationRecommenders: [
      { recommendationId: "r1", contactId: "c1" },
      { recommendationId: "r1", contactId: "profile-id" },
    ],
  });
  assert.ok(result.ok);
  assert.equal(result.backup.showRecommenders, undefined);
  assert.equal(result.backup.recommendationRecommenders, undefined);
  assert.deepEqual(result.backup.recommenders, [
    {
      id: "show:s1:contact:c1",
      userId: "local",
      profileId: "p",
      parentKind: "show",
      parentId: "s1",
      contactId: "c1",
      name: "Sid",
      createdAt: 1234,
    },
    {
      id: "recommendation:r1:contact:c1",
      userId: "local",
      profileId: "p",
      parentKind: "recommendation",
      parentId: "r1",
      contactId: "c1",
      name: "Sid",
      createdAt: 1234,
    },
  ]);
});

test("backups carry recommender rows: full keeps them, shows-only keeps links to friends still there", async () => {
  const { server, baseUrl } = await startApp([dataIORoutes]);
  try {
    insertShow("backup-show", "Slow Horses");
    insertRecommendation("backup-rec", "Shogun");
    insertContact("backup-sid", "Sid");
    insertRecommenderRow("show", "backup-show", "backup-sid", "Sid");
    insertRecommenderRow("recommendation", "backup-rec", null, "Uncle Bob");
    const exportAs = async (type: string) =>
      (await (await fetch(`${baseUrl}/api/export?type=${type}`)).json()) as Row & {
        recommenders: Row[];
      };
    const importBackup = (backup: Row, strategy: string) =>
      fetch(`${baseUrl}/api/import`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ backup, strategy }),
      });
    const ownRows = () =>
      rows(
        `SELECT r.parentKind, COALESCE(s.title, rec.title) AS parent, r.contactId, r.name FROM recommenders r
         LEFT JOIN shows s ON r.parentKind = 'show' AND s.id = r.parentId
         LEFT JOIN recommendations rec ON r.parentKind = 'recommendation' AND rec.id = r.parentId
         WHERE r.profileId = ? AND COALESCE(s.title, rec.title) IN ('Slow Horses', 'Shogun') ORDER BY parent`,
        PROFILE,
      );
    const before = ownRows();
    assert.equal(before.length, 2);

    const showsOnly = await exportAs("shows");
    assert.ok(showsOnly.recommenders.every((row) => row.parentKind === "show"));
    // Replace gives the shows new ids; their rows follow, still linked to
    // Sid, who is not in the backup but is still a friend.
    assert.equal((await importBackup(showsOnly, "replace")).status, 200);
    assert.deepEqual(ownRows(), before);

    const full = await exportAs("full");
    assert.ok(full.recommenders.length >= 2);
    const ids = rows("SELECT id FROM recommenders ORDER BY id");
    assert.equal((await importBackup(full, "replace")).status, 200);
    assert.deepEqual(rows("SELECT id FROM recommenders ORDER BY id"), ids);
    assert.deepEqual(ownRows(), before);
  } finally {
    server.close();
  }
});
