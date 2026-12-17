import assert from "node:assert/strict";
import Database from "better-sqlite3";
import test from "node:test";

import { buildBaseSchema } from "../../database-migrations";
import {
  CONTACT_UPDATABLE_COLUMNS,
  PROFILE_UPDATABLE_COLUMNS,
  RECOMMENDATION_UPDATABLE_COLUMNS,
  SHOW_UPDATABLE_COLUMNS,
  SOURCE_UPDATABLE_COLUMNS,
} from "../updateClause";

// The columns no edit may write, per table. Every other column must be in
// the table's allow-list, because `buildUpdateClause` drops a key that is
// not, from every PATCH and every synced update, with only a log line.
const NOT_EDITABLE: Record<string, { allowed: Set<string>; columns: string[] }> = {
  shows: {
    allowed: SHOW_UPDATABLE_COLUMNS,
    // A title's media type is fixed when it is created.
    columns: ["id", "profileId", "mediaType", "createdAt", "updatedAt", "availableSince"],
  },
  sources: { allowed: SOURCE_UPDATABLE_COLUMNS, columns: ["id", "profileId", "updatedAt"] },
  recommendations: {
    allowed: RECOMMENDATION_UPDATABLE_COLUMNS,
    // TMDB details are fetched by each side for itself, never sent as an edit.
    columns: ["id", "profileId", "mediaType", "tmdbData", "createdAt", "updatedAt"],
  },
  contacts: { allowed: CONTACT_UPDATABLE_COLUMNS, columns: ["id", "profileId", "updatedAt"] },
  profiles: {
    allowed: PROFILE_UPDATABLE_COLUMNS,
    // Joining and leaving the household list go through their own rules
    // (applyHouseholdSourcesChange), not the allow-list.
    columns: [
      "id",
      "originKind",
      "originDeviceId",
      "originDeviceName",
      "createdAt",
      "useHouseholdSources",
      "householdJoinedAt",
    ],
  },
};

test("every column an edit can change is in its table's allow-list", () => {
  const db = new Database(":memory:");
  buildBaseSchema(db);
  for (const [table, { allowed, columns }] of Object.entries(NOT_EDITABLE)) {
    const schemaColumns = (
      db.prepare(`PRAGMA table_info(${table})`).all() as Array<{ name: string }>
    ).map((c) => c.name);
    assert.deepEqual(
      schemaColumns.filter((name) => !allowed.has(name)).sort(),
      [...columns].sort(),
      `${table}: add a new column to its allow-list in updateClause.ts, or here if no edit may write it`,
    );
    assert.deepEqual(
      [...allowed].filter((name) => !schemaColumns.includes(name)),
      [],
      `${table}: its allow-list names a column the table does not have`,
    );
  }
});
