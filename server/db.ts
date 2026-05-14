/*
 * SPDX-License-Identifier: MIT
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
import { applyMigrations, LATEST_SCHEMA_VERSION } from "../database-migrations";
import type { CountRow } from "./db/types";

const dbName = process.env.DB_NAME || "mytv.db";
export const db = new Database(dbName);
db.pragma('journal_mode = WAL');
db.pragma('synchronous = NORMAL');
db.pragma('temp_store = MEMORY');
db.pragma('cache_size = -10000'); // 10MB cache

// Pidfile lives next to the DB so it inherits the same configurable
// location: `DB_NAME=/var/lib/mytv/foo.db` → `/var/lib/mytv/foo.pid`.
// The default `mytv.db` resolves to `mytv.pid` in the working
// directory. Used by the stop scripts to find the running instance
// instead of probing a hardcoded port (which is fragile and would
// kill an unrelated process if something else has taken the port).
const parsedDbPath = path.parse(dbName);
export const PIDFILE_PATH = path.join(parsedDbPath.dir, parsedDbPath.name + '.pid');

export function writePidfile(): void {
  fs.writeFileSync(PIDFILE_PATH, String(process.pid) + '\n');
}

// Only remove the pidfile if it still names *us*. Guards against an
// interleaving where a second process replaced the file between our
// startup and shutdown — under normal operation the write happens
// only after `app.listen` binds successfully, so EADDRINUSE
// short-circuits the second start before it gets here.
function removePidfile(): void {
  try {
    const contents = fs.readFileSync(PIDFILE_PATH, 'utf8').trim();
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
const isFreshInstall = (db
  .prepare("SELECT count(*) as count FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")
  .get() as CountRow).count === 0;

// Schema bootstrap. CREATE TABLE IF NOT EXISTS so re-running on an
// existing database is a no-op; the actual migration of older
// schemas to the current shape lives in `database-migrations.ts`
// (versioned via PRAGMA user_version) and runs at the bottom of
// this file when `isFreshInstall` is false.
db.exec(`
  CREATE TABLE IF NOT EXISTS profiles (
    id TEXT PRIMARY KEY,
    accountId TEXT DEFAULT 'local',
    name TEXT NOT NULL,
    avatar TEXT,
    createdAt DATETIME DEFAULT CURRENT_TIMESTAMP
  );

  CREATE TABLE IF NOT EXISTS shows (
    id TEXT PRIMARY KEY,
    userId TEXT NOT NULL,
    profileId TEXT,
    title TEXT NOT NULL,
    service TEXT,
    tmdbId INTEGER,
    currentSeason INTEGER DEFAULT 1,
    currentEpisode INTEGER DEFAULT 0,
    status TEXT DEFAULT 'watching',
    posterUrl TEXT,
    nextEpisodeReleaseDate TEXT,
    lastAiredDate TEXT,
    totalSeasons INTEGER,
    totalEpisodes INTEGER,
    tmdbData TEXT,
    isArchived BOOLEAN DEFAULT 0,
    lastAcknowledgedEpisode TEXT,
    rating INTEGER,
    comments TEXT,
    lastWatchedAt DATETIME,
    createdAt DATETIME DEFAULT CURRENT_TIMESTAMP,
    updatedAt DATETIME DEFAULT CURRENT_TIMESTAMP
  );

  CREATE TABLE IF NOT EXISTS sources (
    id TEXT PRIMARY KEY,
    userId TEXT,
    profileId TEXT,
    name TEXT NOT NULL,
    type TEXT NOT NULL,
    isActive BOOLEAN DEFAULT 1,
    networkName TEXT,
    aliasForSourceId TEXT,
    providedBySourceId TEXT,
    suspendedAt DATETIME,
    updatedAt DATETIME DEFAULT CURRENT_TIMESTAMP
  );

  CREATE TABLE IF NOT EXISTS recommendations (
    id TEXT PRIMARY KEY,
    userId TEXT NOT NULL,
    profileId TEXT,
    title TEXT NOT NULL,
    recommender TEXT,
    notes TEXT,
    service TEXT,
    tmdbId INTEGER,
    posterUrl TEXT,
    createdAt DATETIME DEFAULT CURRENT_TIMESTAMP
  );

  CREATE TABLE IF NOT EXISTS contacts (
    id TEXT PRIMARY KEY,
    userId TEXT NOT NULL,
    profileId TEXT,
    name TEXT NOT NULL,
    friendProfileId TEXT,
    secret TEXT,
    updatedAt DATETIME DEFAULT CURRENT_TIMESTAMP
  );

  CREATE TABLE IF NOT EXISTS show_recommenders (
    showId TEXT NOT NULL,
    contactId TEXT NOT NULL,
    PRIMARY KEY (showId, contactId)
  );

  CREATE TABLE IF NOT EXISTS recommendation_recommenders (
    recommendationId TEXT NOT NULL,
    contactId TEXT NOT NULL,
    PRIMARY KEY (recommendationId, contactId)
  );

  CREATE TABLE IF NOT EXISTS network_preferences (
    userId TEXT NOT NULL,
    profileId TEXT,
    networkName TEXT NOT NULL,
    serviceName TEXT NOT NULL,
    updatedAt DATETIME DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (userId, networkName)
  );

  CREATE TABLE IF NOT EXISTS received_recommendations (
    id TEXT PRIMARY KEY,
    userId TEXT NOT NULL,
    profileId TEXT NOT NULL,
    tmdbId INTEGER,
    contactId TEXT NOT NULL,
    receivedAt DATETIME DEFAULT CURRENT_TIMESTAMP
  );

  CREATE TABLE IF NOT EXISTS sent_recommendations (
    recommendationId TEXT NOT NULL,
    contactId TEXT NOT NULL,
    sentAt DATETIME DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (recommendationId, contactId)
  );

  CREATE TABLE IF NOT EXISTS pending_recommendations (
    id TEXT PRIMARY KEY,
    senderProfileId TEXT NOT NULL,
    recipientProfileId TEXT NOT NULL,
    recommendationIds TEXT NOT NULL,
    sentAt DATETIME DEFAULT CURRENT_TIMESTAMP,
    status TEXT DEFAULT 'pending'
  );

  CREATE TABLE IF NOT EXISTS account_settings (
    accountId TEXT NOT NULL,
    key TEXT NOT NULL,
    value TEXT,
    updatedAt DATETIME DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (accountId, key)
  );

  CREATE TABLE IF NOT EXISTS instance (
    singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
    instanceId TEXT NOT NULL,
    createdAt DATETIME DEFAULT CURRENT_TIMESTAMP
  );

  CREATE INDEX IF NOT EXISTS idx_shows_user_updated ON shows (userId, updatedAt DESC);
  CREATE INDEX IF NOT EXISTS idx_shows_user_status ON shows (userId, status);
  CREATE INDEX IF NOT EXISTS idx_shows_user_archived ON shows (userId, isArchived);
  CREATE INDEX IF NOT EXISTS idx_recommendations_user ON recommendations (userId, createdAt DESC);
  CREATE INDEX IF NOT EXISTS idx_received_recommendations_user ON received_recommendations (userId);
  CREATE INDEX IF NOT EXISTS idx_pending_recommendations_recipient ON pending_recommendations (recipientProfileId);
  -- idx_contacts_profile is not in this block: on an upgrade install
  -- the contacts.profileId column doesn't exist yet at bootstrap time
  -- (migration v12 adds it), and the IF NOT EXISTS guard doesn't
  -- protect against a missing column. The upgrade path gets the
  -- index from migration v12; the fresh-install path below creates
  -- it explicitly since it skips migrations.
  CREATE INDEX IF NOT EXISTS idx_sources_user ON sources (userId);
`);

if (isFreshInstall) {
  db.exec(`CREATE INDEX IF NOT EXISTS idx_contacts_profile ON contacts (profileId);`);
  db.pragma(`user_version = ${LATEST_SCHEMA_VERSION}`);
  console.log(`[DB] Fresh install: schema initialized at v${LATEST_SCHEMA_VERSION}`);
} else {
  applyMigrations(db);
}

if (process.env.AUTHORIZATION_REQUIRED !== 'true') {
  const profileCount = db.prepare("SELECT COUNT(*) as count FROM profiles").get() as CountRow;
  if (profileCount.count === 0) {
    console.log("No profiles found. Starting fresh.");
  }
}
