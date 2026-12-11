/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Singleton SQLite connection used by every server module.
//
// Imported as a default value so callers don't have to thread it
// through function arguments. The schema bootstrap and the
// PRAGMA-based migration system both run at module load time, so
// any `import { db } from './db'` is guaranteed to see a ready
// database with all expected tables and columns.

import Database from "better-sqlite3";
import fs from "fs";
import path from "path";
import { applyMigrations, buildBaseSchema, LATEST_SCHEMA_VERSION } from "../database-migrations";
import type { CountRow } from "./db/types";

const dbName = process.env.DB_NAME || "mytv.db";
export const db = new Database(dbName);
db.pragma("journal_mode = WAL");
db.pragma("synchronous = NORMAL");
db.pragma("temp_store = MEMORY");
db.pragma("cache_size = -10000"); // 10MB cache

// The key names and titles are matched by, ignoring case: trimmed and
// lowercased as both clients do it. SQLite's LOWER() folds only ASCII, so
// "É" would not match "é" here while it does on a device.
db.function("match_key", { deterministic: true }, (value: unknown) =>
  typeof value === "string" ? value.trim().toLowerCase() : value,
);

// Pidfile lives next to the DB so it inherits the same configurable
// location: `DB_NAME=/var/lib/mytv/foo.db` → `/var/lib/mytv/foo.pid`.
// The default `mytv.db` resolves to `mytv.pid` in the working
// directory. Used by the stop scripts to find the running instance
// instead of probing a hardcoded port (which is fragile and would
// kill an unrelated process if something else has taken the port).
const parsedDbPath = path.parse(dbName);
export const PIDFILE_PATH = path.join(parsedDbPath.dir, parsedDbPath.name + ".pid");

// The folder holding the database, where what belongs with it lives too:
// the pidfile, and the bundled Caddy's data (server/bundledCaddy.ts), whose
// certificate authority devices trust and so must move with the database.
export const DATA_DIR = path.resolve(parsedDbPath.dir);

export function writePidfile(): void {
  fs.writeFileSync(PIDFILE_PATH, String(process.pid) + "\n");
}

// Only remove the pidfile if it still names *us*. Guards against an
// interleaving where a second process replaced the file between our
// startup and shutdown — under normal operation the write happens
// only after `app.listen` binds successfully, so EADDRINUSE
// short-circuits the second start before it gets here.
function removePidfile(): void {
  try {
    const contents = fs.readFileSync(PIDFILE_PATH, "utf8").trim();
    if (contents === String(process.pid)) {
      fs.unlinkSync(PIDFILE_PATH);
    }
  } catch {
    // best-effort: missing file / read race / unlink race all fine
  }
}

// Graceful shutdown to clean up WAL and SHM files. Registered once
// at module load so any process termination signal closes the
// connection cleanly.
const handleGracefulShutdown = () => {
  console.log("Shutting down cleanly, closing database...");
  removePidfile();
  db.close();
  process.exit(0);
};

process.on("SIGINT", handleGracefulShutdown);
process.on("SIGTERM", handleGracefulShutdown);
process.on("SIGHUP", handleGracefulShutdown);

// Detect fresh install before the bootstrap creates any tables.
// A fresh install can skip the migration ladder entirely: every
// CREATE TABLE below is already in the latest shape, so once
// they're created we just stamp `user_version` at the latest and
// `applyMigrations` becomes a no-op. An existing database keeps
// the old behavior — bootstrap is a no-op for tables it already
// has, and the migrations run to bring it up to the latest shape.
const isFreshInstall =
  (
    db
      .prepare(
        "SELECT count(*) as count FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",
      )
      .get() as CountRow
  ).count === 0;

// Two paths from here:
//   - Fresh install: `buildBaseSchema(db)` creates every table and
//     index in their latest shape, we stamp `user_version` at LATEST
//     directly, and `applyMigrations` is skipped.
//   - Existing install: `applyMigrations` brings it up to LATEST,
//     or refuses one from before the migration baseline. No schema
//     bootstrap here, because the ladder is self-contained.
if (isFreshInstall) {
  buildBaseSchema(db);
  db.pragma(`user_version = ${LATEST_SCHEMA_VERSION}`);

  // Seed `householdSources=true` for the synthetic `local` account
  // on no-auth installs. The no-auth deployment is the "everyone in
  // this house is the same group" model, so shared sources is the
  // friendly default. An existing install takes the
  // `applyMigrations` path and never gets this row written; without
  // an explicit value `isHouseholdMode` falls back to `false`.
  db.prepare(
    `
    INSERT INTO account_settings (accountId, key, value)
    VALUES ('local', 'householdSources', 'true')
  `,
  ).run();

  console.log(`[DB] Fresh install: schema initialized at v${LATEST_SCHEMA_VERSION}`);
} else {
  applyMigrations(db);
}

const profileCount = db.prepare("SELECT COUNT(*) as count FROM profiles").get() as CountRow;
if (profileCount.count === 0) {
  console.log("No profiles found. Starting fresh.");
}

// Shrinks the file after an operation that removes a lot at once
// (deleting a profile, a Replace restore, Delete All My Data). SQLite
// reuses freed pages but never returns them, so without this the file
// stays at its largest size. These operations are rare and the user waits
// for them, so the rewrite and the writes it blocks go unnoticed. Called
// after the delete has committed, because VACUUM cannot run inside a
// transaction; a failure is logged rather than reported, since the delete
// itself succeeded.
export function compactDatabase(): void {
  try {
    db.exec("VACUUM");
    db.pragma("optimize");
  } catch (error) {
    console.error("[DB] Compaction failed:", error);
  }
}
