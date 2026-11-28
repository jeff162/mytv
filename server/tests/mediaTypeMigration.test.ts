import assert from "node:assert/strict";
import test from "node:test";

const { default: Database } = await import("better-sqlite3");
const { applyMigrations, buildBaseSchema } = await import("../../database-migrations");

const TITLE_TABLES = [
  "shows",
  "recommendations",
  "received_recommendations",
  "sent_recommendations",
];

// A schema-34 database: the current baseline without media types, holding
// a title in each table and a household send.
function buildVersion34Database() {
  const db = new Database(":memory:");
  buildBaseSchema(db);
  for (const table of TITLE_TABLES) db.exec(`ALTER TABLE ${table} DROP COLUMN mediaType`);
  db.exec(`
    INSERT INTO shows (id, userId, profileId, title, tmdbId) VALUES ('show-1', 'local', 'p1', 'Severance', 95396);
    INSERT INTO recommendations (id, userId, profileId, title, tmdbId) VALUES ('rec-1', 'local', 'p1', 'Silo', 125988);
    INSERT INTO received_recommendations (id, userId, profileId, tmdbId, contactId, title) VALUES ('received-1', 'local', 'p1', 125988, 'c1', 'Silo');
    INSERT INTO sent_recommendations (id, userId, profileId, friendProfileId, tmdbId, title) VALUES ('sent-1', 'local', 'p1', 'p2', 95396, 'Severance');
  `);
  db.prepare(
    "INSERT INTO pending_recommendations (id, senderProfileId, recipientProfileId, shows) VALUES ('send-1', 'p1', 'p2', ?)",
  ).run(JSON.stringify([{ title: "Severance", service: null, tmdbId: 95396, posterUrl: null }]));
  db.pragma("user_version = 34");
  return db;
}

test("migration 35 makes every title TV and refuses any other media type", () => {
  const db = buildVersion34Database();
  applyMigrations(db, 35);

  for (const table of TITLE_TABLES) {
    assert.deepEqual(db.prepare(`SELECT mediaType FROM ${table}`).all(), [{ mediaType: "tv" }]);
    assert.throws(
      () => db.prepare(`UPDATE ${table} SET mediaType = 'person'`).run(),
      /CHECK constraint failed/,
    );
  }
  const { shows } = db.prepare("SELECT shows FROM pending_recommendations").get() as {
    shows: string;
  };
  assert.deepEqual(JSON.parse(shows), [
    { title: "Severance", service: null, tmdbId: 95396, posterUrl: null, mediaType: "tv" },
  ]);
});
