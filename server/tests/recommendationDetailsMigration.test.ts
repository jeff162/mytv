import assert from "node:assert/strict";
import test from "node:test";

const { default: Database } = await import("better-sqlite3");
const { applyMigrations, buildBaseSchema } = await import("../../database-migrations");

test("migration 23 adds empty TMDB details to existing recommendations", () => {
  // A schema-22 database: the current baseline without what migration 23 adds.
  const db = new Database(":memory:");
  buildBaseSchema(db);
  db.exec("ALTER TABLE recommendations DROP COLUMN tmdbData");
  db.pragma("user_version = 22");
  db.exec(
    "INSERT INTO recommendations (id, userId, profileId, title, tmdbId, updatedAt) VALUES ('rec-1', 'local', 'bob', 'Severance', 95396, 1000)",
  );

  applyMigrations(db, 23);

  assert.deepEqual(db.prepare("SELECT id, tmdbData, updatedAt FROM recommendations").all(), [
    { id: "rec-1", tmdbData: null, updatedAt: 1000 },
  ]);
});
