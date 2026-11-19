import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-show-rating-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { default: Database } = await import("better-sqlite3");
const { db } = await import("../db");
const { applyMigrations, buildBaseSchema } = await import("../../database-migrations");
const { upgradeBackupFormat } = await import("../backupFormat");
const showsRoutes = (await import("../routes/shows")).default;
const syncRoutes = (await import("../routes/sync")).default;

// Requests without x-profile-id act as `primary-user` when there is no
// profile, and sync refuses an unknown profile, so it has to exist.
db.prepare(
  "INSERT INTO profiles (id, name, shareSecret) VALUES ('primary-user', 'Primary', 'PRIMARY1')",
).run();
const count = (sql: string) => (db.prepare(sql).get() as { n: number }).n;

// A schema-31 database: ratings out of 5 and no "Suggest to others".
function buildVersion31Database() {
  const old = new Database(":memory:");
  buildBaseSchema(old);
  old.exec("ALTER TABLE shows DROP COLUMN suggestToOthers");
  old.pragma("user_version = 31");
  const insert = old.prepare(
    "INSERT INTO shows (id, userId, profileId, title, rating) VALUES (?, 'local', 'p', ?, ?)",
  );
  for (const [id, rating] of [
    ["unrated-null", null],
    ["unrated-zero", 0],
    ["r1", 1],
    ["r2", 2],
    ["r3", 3],
    ["r4", 4],
    ["r5", 5],
  ] as const) {
    insert.run(id, id, rating);
  }
  const log = old.prepare(
    `INSERT INTO sync_operations (operationId, accountId, profileId, deviceId, entityType, entityId, action, payload, createdAt)
     VALUES (?, 'local', 'p', 'd', ?, ?, ?, ?, 1)`,
  );
  log.run("op-rated", "show", "r5", "update", JSON.stringify({ id: "r5", rating: 5 }));
  log.run("op-two", "show", "r2", "update", JSON.stringify({ id: "r2", rating: 2 }));
  log.run("op-comment", "show", "r1", "update", JSON.stringify({ id: "r1", comments: "hi" }));
  log.run("op-delete", "show", "r1", "delete", JSON.stringify({ id: "r1" }));
  return old;
}

test("migration 32 maps ratings out of 5 to out of 3, in rows and the sync log", () => {
  const upgraded = buildVersion31Database();
  applyMigrations(upgraded, 32);

  assert.deepEqual(
    upgraded.prepare("SELECT id, rating, suggestToOthers FROM shows ORDER BY id").all(),
    [
      { id: "r1", rating: 1, suggestToOthers: 0 },
      { id: "r2", rating: 1, suggestToOthers: 0 },
      { id: "r3", rating: 2, suggestToOthers: 0 },
      { id: "r4", rating: 3, suggestToOthers: 0 },
      { id: "r5", rating: 3, suggestToOthers: 0 },
      { id: "unrated-null", rating: null, suggestToOthers: 0 },
      { id: "unrated-zero", rating: 0, suggestToOthers: 0 },
    ],
  );
  const payloads = Object.fromEntries(
    (
      upgraded.prepare("SELECT operationId, payload FROM sync_operations").all() as Array<{
        operationId: string;
        payload: string;
      }>
    ).map((row) => [row.operationId, JSON.parse(row.payload)]),
  );
  assert.deepEqual(payloads, {
    "op-rated": { id: "r5", rating: 3 },
    "op-two": { id: "r2", rating: 1 },
    "op-comment": { id: "r1", comments: "hi" },
    "op-delete": { id: "r1" },
  });
});

test("an upgraded database ends with the same shows table as a fresh one", () => {
  const upgraded = buildVersion31Database();
  applyMigrations(upgraded, 32);
  const fresh = new Database(":memory:");
  buildBaseSchema(fresh);
  const shape = (database: InstanceType<typeof Database>) =>
    (
      database.prepare("PRAGMA table_info(shows)").all() as Array<{
        name: string;
        type: string;
        notnull: number;
        dflt_value: unknown;
      }>
    )
      .map((column) => `${column.name} ${column.type} ${column.notnull} ${column.dflt_value}`)
      .sort();
  assert.deepEqual(shape(upgraded), shape(fresh));
});

test("a format 3 backup's ratings are mapped to out of 3", () => {
  const result = upgradeBackupFormat({
    type: "mytv-backup-all",
    backupFormat: 3,
    shows: [
      { id: "a", rating: 5 },
      { id: "b", rating: 3 },
      { id: "c", rating: 2 },
      { id: "d", rating: 0 },
      { id: "e", rating: null },
      { id: "f" },
    ],
  });
  assert.ok(result.ok);
  assert.deepEqual(
    (result.backup.shows as Array<Record<string, unknown>>).map((show) => show.rating),
    [3, 2, 1, 0, null, undefined],
  );
});

// Every entry point refuses a rating the dialog cannot show.
test("routes and sync push refuse a rating outside 0 to 3", async () => {
  const { server, baseUrl } = await startApp([showsRoutes, syncRoutes]);
  try {
    const json = { "content-type": "application/json" };
    const refusedCreate = await fetch(`${baseUrl}/api/shows`, {
      method: "POST",
      headers: json,
      body: JSON.stringify({ title: "Too good", rating: 5 }),
    });
    assert.equal(refusedCreate.status, 400);
    assert.equal(count("SELECT COUNT(*) AS n FROM shows WHERE title = 'Too good'"), 0);

    const created = (await (
      await fetch(`${baseUrl}/api/shows`, {
        method: "POST",
        headers: json,
        body: JSON.stringify({ title: "Severance", rating: 3 }),
      })
    ).json()) as { id: string };
    const rating = () =>
      (db.prepare("SELECT rating FROM shows WHERE id = ?").get(created.id) as { rating: number })
        .rating;

    for (const bad of [4, -1, 2.5, "2"]) {
      const patched = await fetch(`${baseUrl}/api/shows/${created.id}`, {
        method: "PATCH",
        headers: json,
        body: JSON.stringify({ rating: bad }),
      });
      assert.equal(patched.status, 400, `PATCH rating ${JSON.stringify(bad)}`);
    }
    assert.equal(rating(), 3);

    // Clearing is allowed, as 0 or null.
    for (const cleared of [0, null]) {
      const patched = await fetch(`${baseUrl}/api/shows/${created.id}`, {
        method: "PATCH",
        headers: json,
        body: JSON.stringify({ rating: cleared }),
      });
      assert.equal(patched.status, 200);
      assert.equal(rating(), cleared);
    }

    const push = await fetch(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: json,
      body: JSON.stringify({
        deviceId: "phone-1",
        cursor: 0,
        operations: [
          {
            operationId: "op-bad-rating",
            deviceId: "phone-1",
            profileId: "primary-user",
            entityType: "show",
            entityId: created.id,
            action: "update",
            payload: { id: created.id, rating: 5, updatedAt: Date.now() },
            createdAt: Date.now(),
          },
        ],
      }),
    });
    const body = (await push.json()) as { errors: Array<{ operationId: string }> };
    assert.deepEqual(
      body.errors.map((error) => error.operationId),
      ["op-bad-rating"],
    );
    assert.equal(rating(), null);
    // Refused, not logged, so no other device pulls it.
    assert.equal(
      count("SELECT COUNT(*) AS n FROM sync_operations WHERE operationId = 'op-bad-rating'"),
      0,
    );
  } finally {
    server.close();
  }
});

test("Suggest to others is stored from the web and from a device, and synced as a flag", async () => {
  const { server, baseUrl } = await startApp([showsRoutes, syncRoutes]);
  try {
    const json = { "content-type": "application/json" };
    const created = (await (
      await fetch(`${baseUrl}/api/shows`, {
        method: "POST",
        headers: json,
        body: JSON.stringify({ title: "Silo" }),
      })
    ).json()) as { id: string };
    const flag = () =>
      (
        db.prepare("SELECT suggestToOthers FROM shows WHERE id = ?").get(created.id) as {
          suggestToOthers: number;
        }
      ).suggestToOthers;
    assert.equal(flag(), 0);

    const patched = await fetch(`${baseUrl}/api/shows/${created.id}`, {
      method: "PATCH",
      headers: json,
      body: JSON.stringify({ suggestToOthers: 1 }),
    });
    assert.equal(patched.status, 200);
    assert.equal(flag(), 1);
    const logged = db
      .prepare(
        "SELECT payload FROM sync_operations WHERE entityId = ? ORDER BY sequence DESC LIMIT 1",
      )
      .get(created.id) as { payload: string };
    assert.equal(JSON.parse(logged.payload).suggestToOthers, true);

    const push = await fetch(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: json,
      body: JSON.stringify({
        deviceId: "phone-1",
        cursor: 0,
        operations: [
          {
            operationId: "op-unsuggest",
            deviceId: "phone-1",
            profileId: "primary-user",
            entityType: "show",
            entityId: created.id,
            action: "update",
            payload: { id: created.id, suggestToOthers: false, updatedAt: Date.now() + 1000 },
            createdAt: Date.now() + 1000,
          },
        ],
      }),
    });
    assert.equal(push.status, 200);
    assert.equal(flag(), 0);
  } finally {
    server.close();
  }
});

async function startApp(routes: Array<express.Router>) {
  const app = express();
  app.use(express.json());
  routes.forEach((route) => app.use(route));
  const server = await new Promise<import("node:http").Server>((resolve) => {
    const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
  });
  const address = server.address();
  if (!address || typeof address === "string") {
    throw new Error("Expected in-process server address");
  }
  return { server, baseUrl: `http://127.0.0.1:${address.port}` };
}
