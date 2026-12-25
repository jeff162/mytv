import assert from "node:assert/strict";
import Database from "better-sqlite3";
import fs from "node:fs";
import test from "node:test";

import { buildBaseSchema } from "../../database-migrations";

// docs/data-model.md says what a row of each table means. A table added to
// either schema, or dropped from it, has to be added or dropped there too.

const read = (file: string) => fs.readFileSync(new URL(`../../${file}`, import.meta.url), "utf8");

const DEVICE_HEADING = "\n## On a device\n";
const [serverPart, deviceAndRest] = read("docs/data-model.md").split(DEVICE_HEADING);

// The tables a section lists: the first cell of each table row.
function listed(section: string): string[] {
  return [...section.matchAll(/^\| `(\w+)` \|/gm)].map((match) => match[1]).sort();
}

test("the data model document lists every server table once", () => {
  const db = new Database(":memory:");
  buildBaseSchema(db);
  const tables = db
    .prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
    .pluck()
    .all() as string[];
  db.close();
  assert.deepEqual(listed(serverPart), tables.sort());
});

test("the data model document lists every table on a device once", () => {
  const source = read("clients/flutter/lib/src/local/local_database.dart");
  const tables = new Set(
    [...source.matchAll(/CREATE TABLE IF NOT EXISTS (\w+)/g)].map((match) => match[1]),
  );
  assert.ok(tables.size > 0);
  assert.deepEqual(listed(deviceAndRest.split("\n## ")[0]), [...tables].sort());
});
