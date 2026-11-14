import assert from "node:assert/strict";
import test from "node:test";

const { default: Database } = await import("better-sqlite3");
const { applyMigrations, buildBaseSchema } = await import("../../database-migrations");

// A schema-20 database: the current baseline without the column migration
// 21 adds.
function buildVersion20Database() {
  const db = new Database(":memory:");
  buildBaseSchema(db);
  db.exec("ALTER TABLE profiles DROP COLUMN shareSecret");
  db.pragma("user_version = 20");
  const insert = (sql: string, ...values: unknown[]) => db.prepare(sql).run(...values);
  insert("INSERT INTO profiles (id, name) VALUES ('alice', 'Alice'), ('bob', 'Bob')");
  insert(
    `INSERT INTO contacts (id, userId, profileId, name, friendProfileId, secret) VALUES
      ('friend-with-secret', 'local', 'alice', 'Carol', 'carol', 'OLDKEY12'),
      ('named-recommender', 'local', 'alice', 'Dave', NULL, NULL),
      ('blank-secret', 'local', 'bob', 'Erin', NULL, '  ')`,
  );
  return db;
}

test("migration 21 gives each profile its own share secret", () => {
  const db = buildVersion20Database();
  applyMigrations(db, 21);

  assert.equal(db.pragma("user_version", { simple: true }), 21);
  const secrets = (
    db.prepare("SELECT shareSecret FROM profiles").all() as Array<{ shareSecret: string }>
  ).map((row) => row.shareSecret);
  assert.equal(secrets.length, 2);
  for (const secret of secrets) assert.match(secret, /^[A-Z0-9]{8}$/);
  assert.notEqual(secrets[0], secrets[1]);
});

test("migration 21 deletes contacts holding a secret and tells devices", () => {
  const db = buildVersion20Database();
  applyMigrations(db, 21);

  const remaining = (
    db.prepare("SELECT id FROM contacts ORDER BY id").all() as Array<{ id: string }>
  ).map((row) => row.id);
  assert.deepEqual(remaining, ["blank-secret", "named-recommender"]);

  // Devices pull the delete and keep a tombstone, so a device cannot push
  // the stale contact back.
  const operations = db
    .prepare(
      "SELECT operationId, profileId, entityType, entityId, action, payload FROM sync_operations",
    )
    .all() as Array<Record<string, string>>;
  assert.equal(operations.length, 1);
  assert.equal(operations[0].profileId, "alice");
  assert.equal(operations[0].entityType, "contact");
  assert.equal(operations[0].entityId, "friend-with-secret");
  assert.equal(operations[0].action, "delete");
  assert.equal(JSON.parse(operations[0].payload).id, "friend-with-secret");

  const tombstone = db
    .prepare(
      "SELECT profileId, entityType, operationId FROM sync_tombstones WHERE entityId = 'friend-with-secret'",
    )
    .get() as Record<string, string>;
  assert.deepEqual(tombstone, {
    profileId: "alice",
    entityType: "contact",
    operationId: operations[0].operationId,
  });
});
