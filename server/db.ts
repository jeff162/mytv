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
import { applyMigrations } from "../database-migrations";
import type { CountRow } from "./db/types";

const dbName = process.env.DB_NAME || "mytv.db";
export const db = new Database(dbName);
db.pragma('journal_mode = WAL');
db.pragma('synchronous = NORMAL');
db.pragma('temp_store = MEMORY');
db.pragma('cache_size = -10000'); // 10MB cache

// Graceful shutdown to clean up WAL and SHM files. Registered once
// at module load so any process termination signal closes the
// connection cleanly.
const handleGracefulShutdown = () => {
  console.log("Shutting down cleanly, closing database...");
  db.close();
  process.exit(0);
};

process.on("SIGINT", handleGracefulShutdown);
process.on("SIGTERM", handleGracefulShutdown);
process.on("SIGHUP", handleGracefulShutdown);

// Schema bootstrap. CREATE TABLE IF NOT EXISTS so re-running on an
// existing database is a no-op; the actual migration of older
// schemas to the current shape lives in `database-migrations.ts`
// (versioned via PRAGMA user_version) and runs at the bottom of
// this file.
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
    networkName TEXT NOT NULL,
    serviceName TEXT NOT NULL,
    updatedAt DATETIME DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (userId, networkName)
  );

  CREATE INDEX IF NOT EXISTS idx_shows_user_updated ON shows (userId, updatedAt DESC);
  CREATE INDEX IF NOT EXISTS idx_shows_user_status ON shows (userId, status);
  CREATE INDEX IF NOT EXISTS idx_shows_user_archived ON shows (userId, isArchived);
  CREATE INDEX IF NOT EXISTS idx_recommendations_user ON recommendations (userId, createdAt DESC);
  CREATE INDEX IF NOT EXISTS idx_contacts_user ON contacts (userId);
  CREATE INDEX IF NOT EXISTS idx_sources_user ON sources (userId);
`);

if (process.env.AUTHORIZATION_REQUIRED !== 'true') {
  const profileCount = db.prepare("SELECT COUNT(*) as count FROM profiles").get() as CountRow;
  if (profileCount.count === 0) {
    console.log("No profiles found. Starting fresh.");
  }
}

applyMigrations(db);
