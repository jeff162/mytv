import assert from "node:assert/strict";
import Database from "better-sqlite3";
import test from "node:test";

import { applyMigrations, buildBaseSchema } from "../../database-migrations";

// Migration 45 turns friends saved with their owner's own profile id, which
// a name-only friend added on a phone was, back into name-only friends, and
// leaves real friends and the shows naming them as they were.
test("migration 45 makes friends saved as yourself name-only again", () => {
  const db = new Database(":memory:");
  buildBaseSchema(db);
  db.exec(`
    INSERT INTO contacts (id, userId, profileId, name, friendProfileId, updatedAt) VALUES
      ('colin', 'local', 'jamie', 'Colin', 'jamie', 7),
      ('cathy', 'local', 'jamie', 'Cathy', 'cathy', 7),
      ('sid', 'local', 'jamie', 'Sid', NULL, 7);
    INSERT INTO recommenders (id, userId, profileId, parentKind, parentId, contactId, name, createdAt)
      VALUES ('r', 'local', 'jamie', 'show', 'show-1', 'colin', 'Colin', 1);
  `);
  db.pragma("user_version = 44");
  applyMigrations(db, 45);

  assert.deepEqual(
    db.prepare("SELECT id, name, friendProfileId, updatedAt FROM contacts ORDER BY id").all(),
    [
      { id: "cathy", name: "Cathy", friendProfileId: "cathy", updatedAt: 7 },
      { id: "colin", name: "Colin", friendProfileId: null, updatedAt: 7 },
      { id: "sid", name: "Sid", friendProfileId: null, updatedAt: 7 },
    ],
  );
  assert.deepEqual(db.prepare("SELECT contactId, name FROM recommenders").all(), [
    { contactId: "colin", name: "Colin" },
  ]);
  db.close();
});
