import assert from "node:assert/strict";
import test from "node:test";

const { default: Database } = await import("better-sqlite3");
const { applyMigrations, buildBaseSchema } = await import("../../database-migrations");

// A schema-28 database: the current baseline with the old sent record,
// keyed by show and contact ids.
function buildVersion28Database() {
  const db = new Database(":memory:");
  buildBaseSchema(db);
  db.exec(`
    DROP INDEX idx_sent_recommendations_profile;
    DROP TABLE sent_recommendations;
    CREATE TABLE sent_recommendations (
      recommendationId TEXT NOT NULL,
      contactId TEXT NOT NULL,
      sentAt INTEGER NOT NULL,
      PRIMARY KEY (recommendationId, contactId)
    );
    INSERT INTO sent_recommendations (recommendationId, contactId, sentAt) VALUES ('show-1', 'contact-1', 1782864000000);
  `);
  db.pragma("user_version = 28");
  return db;
}

test("migration 29 recreates the sent record keyed by friend profile and show", () => {
  const db = buildVersion28Database();
  applyMigrations(db, 29);

  const columns = (
    db.prepare("PRAGMA table_info(sent_recommendations)").all() as Array<{
      name: string;
    }>
  ).map((column) => column.name);
  assert.deepEqual(columns, [
    "id",
    "userId",
    "profileId",
    "friendProfileId",
    "tmdbId",
    "title",
    "sentAt",
  ]);
  // The old rows named shows and contacts by ids nothing can read back.
  assert.equal(
    (db.prepare("SELECT COUNT(*) AS count FROM sent_recommendations").get() as { count: number })
      .count,
    0,
  );
});
