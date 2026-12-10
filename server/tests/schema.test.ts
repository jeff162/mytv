import assert from "node:assert/strict";
import Database from "better-sqlite3";
import test from "node:test";

import {
  applyMigrations,
  BASELINE_SCHEMA_VERSION,
  buildBaseSchema,
  LATEST_SCHEMA_VERSION,
} from "../../database-migrations";

test("a database from before the baseline is refused and left as it was", () => {
  const db = new Database(":memory:");
  buildBaseSchema(db);
  db.pragma(`user_version = ${BASELINE_SCHEMA_VERSION - 1}`);
  assert.throws(() => applyMigrations(db), /can't be upgraded/);
  assert.equal(db.pragma("user_version", { simple: true }), BASELINE_SCHEMA_VERSION - 1);
});

test("a baseline database is brought up to the latest version", () => {
  const db = new Database(":memory:");
  buildBaseSchema(db);
  db.pragma(`user_version = ${BASELINE_SCHEMA_VERSION}`);
  applyMigrations(db);
  assert.equal(db.pragma("user_version", { simple: true }), LATEST_SCHEMA_VERSION);
});

test("every timestamp column is an integer with no text default", () => {
  // Derived from the schema so a timestamp column added later is checked
  // without anyone remembering to list it here.
  const fresh = new Database(":memory:");
  buildBaseSchema(fresh);
  const columns = fresh
    .prepare(
      `SELECT m.name AS tableName, p.name AS columnName, p.type, p.dflt_value AS defaultValue
       FROM sqlite_master m, pragma_table_info(m.name) p
       WHERE m.type = 'table' AND p.name LIKE '%At'`,
    )
    .all() as Array<{
    tableName: string;
    columnName: string;
    type: string;
    defaultValue: string | null;
  }>;
  assert.ok(columns.length > 0);
  for (const column of columns) {
    const label = `${column.tableName}.${column.columnName}`;
    assert.equal(column.type, "INTEGER", label);
    assert.ok(!/CURRENT_TIMESTAMP|datetime|strftime/i.test(column.defaultValue ?? ""), label);
  }

  // A row inserted without timestamps gets numeric defaults.
  fresh.prepare("INSERT INTO profiles (id, name) VALUES ('p', 'Default')").run();
  const row = fresh.prepare("SELECT typeof(createdAt) AS type FROM profiles").get() as {
    type: string;
  };
  assert.equal(row.type, "integer");
});
