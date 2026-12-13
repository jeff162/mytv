import Database from "better-sqlite3";
import fs from "node:fs";

import { BASELINE_SCHEMA_VERSION } from "../../database-migrations";

/** An empty database as BASELINE_SCHEMA_VERSION left it, for the migrations to upgrade. */
export function baselineDatabase(): Database.Database {
  const db = new Database(":memory:");
  db.exec(fs.readFileSync(new URL("./baseline-schema.sql", import.meta.url), "utf8"));
  db.pragma(`user_version = ${BASELINE_SCHEMA_VERSION}`);
  return db;
}
