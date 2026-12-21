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
// "É" would not match "é" here while it does on a device. `match_key` in
// SQL, `matchKey` in code.
export function matchKey(value: string): string {
  return value.trim().toLowerCase();
}
db.function("match_key", { deterministic: true }, (value: unknown) =>
  typeof value === "string" ? matchKey(value) : value,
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

// Closing the database folds the WAL file into it and removes the WAL and
// SHM files, so `mytv.db` alone is the whole database for someone copying
// it. Done as the process exits, because it ends in more ways than a signal:
// the desktop app quits when its window closes, or restarts. Nothing may be
// thrown here, or the exit handlers after this one (the one that stops Caddy)
// would not run.
process.on("exit", () => {
  removePidfile();
  try {
    db.close();
  } catch (error) {
    console.error("Failed to close the database:", error);
  }
});

const handleGracefulShutdown = () => {
  console.log("Shutting down cleanly, closing database...");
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

// Whether [error] is the database failing on its own account (a full disk,
// a locked file) rather than on the change, so the same change may well apply
// when sent again. A device's push and the web app's offline replay keep such
// a change to send again, and drop one that failed for any other reason,
// which would only fail again and hold up the changes queued behind it.
//
// Listed by the codes that can pass, not by those that can't: most SQLite
// codes are the statement's own fault. SQLITE_ERROR is a bug in the SQL ("no
// such column"), and SQLITE_MISMATCH, SQLITE_TOOBIG or SQLITE_RANGE fail the
// same way every time; counting those as passing held the change first in the
// queue for good, with every later change waiting behind it.
const TRANSIENT_SQLITE_CODES = [
  "SQLITE_BUSY",
  "SQLITE_LOCKED",
  "SQLITE_FULL",
  "SQLITE_IOERR",
  "SQLITE_NOMEM",
  "SQLITE_CANTOPEN",
  "SQLITE_READONLY",
  "SQLITE_PROTOCOL",
];

export function isTransientDatabaseError(error: unknown): boolean {
  const code = String((error as { code?: unknown } | null)?.code ?? "");
  // An extended code adds to its primary one: SQLITE_IOERR_WRITE.
  return TRANSIENT_SQLITE_CODES.some(
    (primary) => code === primary || code.startsWith(`${primary}_`),
  );
}
