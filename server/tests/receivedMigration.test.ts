import assert from "node:assert/strict";
import test from "node:test";

const { default: Database } = await import("better-sqlite3");
const { applyMigrations, buildBaseSchema } = await import("../../database-migrations");

// A schema-21 database: the current baseline without what migration 22 adds.
function buildVersion21Database() {
  const db = new Database(":memory:");
  buildBaseSchema(db);
  db.exec(`
    DROP INDEX idx_received_recommendations_profile;
    ALTER TABLE received_recommendations DROP COLUMN friendProfileId;
    ALTER TABLE received_recommendations DROP COLUMN title;
  `);
  db.pragma("user_version = 21");
  db.exec(`
    INSERT INTO contacts (id, userId, profileId, name, friendProfileId, secret)
      VALUES ('contact-alice', 'local', 'bob', 'Alice', 'alice-profile', 'ALICEKEY');
    INSERT INTO received_recommendations (id, userId, profileId, tmdbId, contactId) VALUES
      ('from-alice', 'local', 'bob', 95396, 'contact-alice'),
      ('from-deleted-contact', 'local', 'bob', 126308, 'gone');
  `);
  return db;
}

test("migration 22 keys received rows by the friend's profile id", () => {
  const db = buildVersion21Database();
  applyMigrations(db, 22);

  const rows = db
    .prepare("SELECT id, friendProfileId, title FROM received_recommendations ORDER BY id")
    .all();
  assert.deepEqual(rows, [
    { id: "from-alice", friendProfileId: "alice-profile", title: null },
    // Its contact is gone, so it can never match a sender again.
    { id: "from-deleted-contact", friendProfileId: null, title: null },
  ]);
});
