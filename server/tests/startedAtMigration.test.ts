import assert from "node:assert/strict";
import Database from "better-sqlite3";
import test from "node:test";

import { applyMigrations, buildBaseSchema } from "../../database-migrations";

// Migration 42 drops the startedAt that migration 40 added, now that no rule
// reads it, and leaves the shows otherwise as they were.
test("migration 42 drops a show's startedAt and keeps the show", () => {
  const db = new Database(":memory:");
  buildBaseSchema(db);
  db.exec("ALTER TABLE shows ADD COLUMN startedAt INTEGER");
  db.exec(`
    INSERT INTO shows (id, userId, profileId, title, currentEpisode, startedAt, updatedAt)
    VALUES ('s', 'local', 'p', 'S', 3, 5, 7)
  `);
  db.pragma("user_version = 41");
  applyMigrations(db, 42);

  const columns = (db.prepare("PRAGMA table_info(shows)").all() as Array<{ name: string }>).map(
    (column) => column.name,
  );
  assert.ok(!columns.includes("startedAt"));
  assert.deepEqual(db.prepare("SELECT id, currentEpisode, updatedAt FROM shows").all(), [
    { id: "s", currentEpisode: 3, updatedAt: 7 },
  ]);
  db.close();
});
