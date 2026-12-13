/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import Database from "better-sqlite3";

/**
 * The schema `buildBaseSchema` creates, and the oldest database the
 * migrations below can upgrade. The ladder was reset here when MyTV went
 * public: every database before then held test data, so the migrations
 * that built up to this schema were dropped rather than kept forever. A
 * database older than this is refused at startup.
 */
export const BASELINE_SCHEMA_VERSION = 47;

/**
 * The current schema version. Bump this when you add a migration
 * below; `applyMigrations` throws if the two disagree.
 *
 * Used by `server/db.ts` to short-circuit migrations on fresh
 * installs: when `buildBaseSchema` creates tables in the latest
 * shape (no pre-existing schema to upgrade from), we set
 * `PRAGMA user_version` to this value directly and `applyMigrations`
 * becomes a no-op.
 *
 * BACKUPS: backups have their own format version
 * (`BACKUP_FORMAT_VERSION` in `server/backupFormat.ts`), so a new
 * migration doesn't change them by itself. If the migration changes
 * what an export writes in a way import can't read as-is (a rename,
 * a split, a change of meaning or units), bump that version and add
 * an upgrade step there. Adding a column usually needs neither.
 *
 * API PROTOCOL: if the migration changes what a request, response or
 * sync payload carries in a way the other side can't read as it is,
 * bump the version in `shared/protocol.json` (see `src/lib/protocol.ts`)
 * and convert the sync log here along with the rows.
 */
export const LATEST_SCHEMA_VERSION = 48;

/**
 * Instants are stored as INTEGER UTC epoch milliseconds (see
 * docs/decisions.md). Calendar dates such as `lastAiredDate` stay
 * `YYYY-MM-DD` text because they name a day, not a moment.
 *
 * Timestamp columns default to this expression so an insert that
 * omits the column still stores a number. SQLite cannot change a
 * column default in place, so a migration that changes one rebuilds
 * the table.
 */
const NOW_MS = "(CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))";

/**
 * Constructs the latest schema in an empty database. `server/db.ts`
 * uses it on fresh installs, then stamps `user_version = LATEST` so
 * `applyMigrations` is a no-op. Keep it in step with the migrations:
 * a fresh install and an upgraded install must end with the same
 * schema.
 *
 * Idempotent on an existing database (every CREATE uses
 * IF NOT EXISTS), so it's safe to call as a safety-net bootstrap.
 */
export function buildBaseSchema(db: Database.Database): void {
  db.exec(`
    CREATE TABLE IF NOT EXISTS profiles (
      id TEXT PRIMARY KEY,
      accountId TEXT DEFAULT 'local',
      name TEXT NOT NULL,
      initials TEXT,
      color TEXT,
      originKind TEXT NOT NULL DEFAULT 'server',
      originDeviceId TEXT,
      originDeviceName TEXT,
      createdAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      useHouseholdSources INTEGER NOT NULL DEFAULT 0,
      householdJoinedAt INTEGER,
      searchForMatches INTEGER NOT NULL DEFAULT 1
    );

    CREATE TABLE IF NOT EXISTS shows (
      id TEXT PRIMARY KEY,
      userId TEXT NOT NULL,
      profileId TEXT,
      title TEXT NOT NULL,
      service TEXT,
      mediaType TEXT NOT NULL DEFAULT 'tv' CHECK (mediaType IN ('tv', 'movie')),
      tmdbId INTEGER,
      currentSeason INTEGER DEFAULT 1,
      currentEpisode INTEGER DEFAULT 0,
      progressVersion INTEGER NOT NULL DEFAULT 1,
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
      suggestToOthers INTEGER NOT NULL DEFAULT 0,
      comments TEXT,
      lastWatchedAt INTEGER,
      createdAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      availableSince INTEGER,
      watchingSpecials INTEGER NOT NULL DEFAULT 0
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
      suspendedAt INTEGER,
      detailsVersion INTEGER NOT NULL DEFAULT 1,
      availabilityVersion INTEGER NOT NULL DEFAULT 1,
      relationshipVersion INTEGER NOT NULL DEFAULT 1,
      updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS}
    );

    CREATE TABLE IF NOT EXISTS recommendations (
      id TEXT PRIMARY KEY,
      userId TEXT NOT NULL,
      profileId TEXT,
      title TEXT NOT NULL,
      notes TEXT,
      service TEXT,
      mediaType TEXT NOT NULL DEFAULT 'tv' CHECK (mediaType IN ('tv', 'movie')),
      tmdbId INTEGER,
      posterUrl TEXT,
      tmdbData TEXT,
      createdAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS}
    );

    CREATE TABLE IF NOT EXISTS contacts (
      id TEXT PRIMARY KEY,
      userId TEXT NOT NULL,
      profileId TEXT,
      name TEXT NOT NULL,
      friendProfileId TEXT,
      updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS}
    );

    CREATE TABLE IF NOT EXISTS recommenders (
      id TEXT PRIMARY KEY,
      userId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      parentKind TEXT NOT NULL,
      parentId TEXT NOT NULL,
      contactId TEXT,
      name TEXT NOT NULL,
      createdAt INTEGER NOT NULL DEFAULT ${NOW_MS}
    );

    CREATE TABLE IF NOT EXISTS episode_marks (
      id TEXT PRIMARY KEY,
      userId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      showId TEXT NOT NULL,
      seasonNumber INTEGER NOT NULL,
      episodeNumber INTEGER NOT NULL,
      state TEXT NOT NULL CHECK (state IN ('watched', 'skipped', 'unwatched', 'cleared')),
      tmdbEpisodeId INTEGER,
      updatedAt INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS received_recommendations (
      id TEXT PRIMARY KEY,
      userId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      mediaType TEXT NOT NULL DEFAULT 'tv' CHECK (mediaType IN ('tv', 'movie')),
      tmdbId INTEGER,
      contactId TEXT NOT NULL,
      receivedAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      friendProfileId TEXT,
      title TEXT
    );

    CREATE TABLE IF NOT EXISTS sent_recommendations (
      id TEXT PRIMARY KEY,
      userId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      friendProfileId TEXT NOT NULL,
      mediaType TEXT NOT NULL DEFAULT 'tv' CHECK (mediaType IN ('tv', 'movie')),
      tmdbId INTEGER,
      title TEXT NOT NULL,
      sentAt INTEGER NOT NULL DEFAULT ${NOW_MS}
    );

    CREATE TABLE IF NOT EXISTS pending_recommendations (
      id TEXT PRIMARY KEY,
      senderProfileId TEXT NOT NULL,
      recipientProfileId TEXT NOT NULL,
      shows TEXT NOT NULL,
      sentAt INTEGER NOT NULL DEFAULT ${NOW_MS}
    );

    CREATE TABLE IF NOT EXISTS private_profiles (
      id TEXT PRIMARY KEY,
      accountId TEXT NOT NULL DEFAULT 'local',
      name TEXT NOT NULL,
      initials TEXT,
      color TEXT,
      originDeviceName TEXT,
      registeredAt INTEGER NOT NULL DEFAULT ${NOW_MS}
    );

    CREATE TABLE IF NOT EXISTS account_settings (
      accountId TEXT NOT NULL,
      key TEXT NOT NULL,
      value TEXT,
      updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      PRIMARY KEY (accountId, key)
    );

    CREATE TABLE IF NOT EXISTS instance (
      singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
      instanceId TEXT NOT NULL,
      createdAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      caddyRootSha256 TEXT
    );

    CREATE TABLE IF NOT EXISTS sync_operations (
      sequence INTEGER PRIMARY KEY AUTOINCREMENT,
      operationId TEXT NOT NULL UNIQUE,
      accountId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      deviceId TEXT NOT NULL,
      entityType TEXT NOT NULL,
      entityId TEXT,
      action TEXT NOT NULL,
      payload TEXT,
      createdAt INTEGER NOT NULL,
      receivedAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      appliedAt INTEGER,
      requestMethod TEXT,
      requestUrl TEXT
    );

    CREATE TABLE IF NOT EXISTS sync_devices (
      deviceId TEXT NOT NULL,
      accountId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      name TEXT,
      lastPulledSequence INTEGER DEFAULT 0,
      createdAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      lastSeenAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      PRIMARY KEY (deviceId, accountId, profileId)
    );

    CREATE TABLE IF NOT EXISTS sync_tombstones (
      accountId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      entityType TEXT NOT NULL,
      entityId TEXT NOT NULL,
      deletedAt INTEGER NOT NULL,
      operationId TEXT,
      PRIMARY KEY (accountId, profileId, entityType, entityId)
    );

    CREATE TABLE IF NOT EXISTS sync_generations (
      accountId TEXT NOT NULL,
      scopeId TEXT NOT NULL,
      generation INTEGER NOT NULL,
      updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      PRIMARY KEY (accountId, scopeId)
    );

    CREATE TABLE IF NOT EXISTS sync_log_floors (
      accountId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      purgedThroughSequence INTEGER NOT NULL,
      updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      PRIMARY KEY (accountId, profileId)
    );

    CREATE TABLE IF NOT EXISTS server_starts (
      number INTEGER PRIMARY KEY,
      id TEXT NOT NULL,
      startedAt INTEGER NOT NULL DEFAULT ${NOW_MS}
    );

    CREATE TABLE IF NOT EXISTS sync_field_edits (
      profileId TEXT NOT NULL,
      entityType TEXT NOT NULL,
      entityId TEXT NOT NULL,
      field TEXT NOT NULL,
      editedAt INTEGER NOT NULL,
      PRIMARY KEY (profileId, entityType, entityId, field)
    );

    CREATE INDEX IF NOT EXISTS idx_shows_user_updated ON shows (userId, updatedAt DESC);
    CREATE INDEX IF NOT EXISTS idx_shows_user_status ON shows (userId, status);
    CREATE INDEX IF NOT EXISTS idx_shows_user_archived ON shows (userId, isArchived);
    CREATE INDEX IF NOT EXISTS idx_recommendations_user ON recommendations (userId, createdAt DESC);
    CREATE INDEX IF NOT EXISTS idx_received_recommendations_user ON received_recommendations (userId);
    CREATE INDEX IF NOT EXISTS idx_received_recommendations_profile ON received_recommendations (profileId, friendProfileId);
    CREATE INDEX IF NOT EXISTS idx_sent_recommendations_profile ON sent_recommendations (profileId, friendProfileId);
    CREATE INDEX IF NOT EXISTS idx_pending_recommendations_recipient ON pending_recommendations (recipientProfileId);
    CREATE INDEX IF NOT EXISTS idx_contacts_profile ON contacts (profileId);
    CREATE INDEX IF NOT EXISTS idx_sources_user ON sources (userId);
    CREATE INDEX IF NOT EXISTS idx_sync_operations_profile_sequence ON sync_operations (accountId, profileId, sequence);
    CREATE INDEX IF NOT EXISTS idx_sync_operations_device_sequence ON sync_operations (deviceId, sequence);
    CREATE INDEX IF NOT EXISTS idx_sync_devices_profile ON sync_devices (accountId, profileId, lastSeenAt DESC);
    CREATE INDEX IF NOT EXISTS idx_sync_tombstones_profile ON sync_tombstones (accountId, profileId, deletedAt DESC);
    CREATE INDEX IF NOT EXISTS idx_recommenders_parent ON recommenders (profileId, parentKind, parentId);
    CREATE INDEX IF NOT EXISTS idx_recommenders_contact ON recommenders (contactId);
    CREATE INDEX IF NOT EXISTS idx_episode_marks_profile ON episode_marks (profileId, showId);
  `);
  createRecommenderTriggers(db);
  createEpisodeMarkTriggers(db);
}

/**
 * A show's delete takes its episode marks (src/lib/episodeMarks.ts), here and
 * on each device, for the reasons given for recommenders below. A migration
 * that rebuilds `shows` must call this again.
 */
export function createEpisodeMarkTriggers(db: Database.Database): void {
  db.exec(`
    CREATE TRIGGER IF NOT EXISTS episode_marks_show_deleted AFTER DELETE ON shows BEGIN
      DELETE FROM episode_marks WHERE showId = OLD.id;
    END;
  `);
}

/**
 * Recommender rows follow their parent and their friend in the database
 * itself, so every path that deletes or renames one (routes, sync, backup
 * restores, Accept, Delete All My Data) does the same without each having
 * to remember: deleting a show or recommendation deletes its rows, and
 * deleting a friend clears the link and keeps the friend's name. Renaming
 * a friend, or storing them again by id as a restore does, renames their
 * rows, so a row's name is always the one to show.
 * Each device's database does the same (Flutter's `LocalDatabase`), so none
 * of this needs syncing. A `REPLACE` does not fire them (recursive triggers
 * are off), so a restore that replaces a row by id keeps its recommenders.
 * A migration that rebuilds one of these tables drops its triggers and must
 * call this again.
 */
export function createRecommenderTriggers(db: Database.Database): void {
  db.exec(`
    CREATE TRIGGER IF NOT EXISTS recommenders_show_deleted AFTER DELETE ON shows BEGIN
      DELETE FROM recommenders WHERE parentKind = 'show' AND parentId = OLD.id;
    END;
    CREATE TRIGGER IF NOT EXISTS recommenders_recommendation_deleted AFTER DELETE ON recommendations BEGIN
      DELETE FROM recommenders WHERE parentKind = 'recommendation' AND parentId = OLD.id;
    END;
    CREATE TRIGGER IF NOT EXISTS recommenders_contact_deleted AFTER DELETE ON contacts BEGIN
      UPDATE recommenders SET contactId = NULL, name = OLD.name WHERE contactId = OLD.id;
    END;
    CREATE TRIGGER IF NOT EXISTS recommenders_contact_renamed AFTER UPDATE OF name ON contacts BEGIN
      UPDATE recommenders SET name = NEW.name WHERE contactId = NEW.id;
    END;
    CREATE TRIGGER IF NOT EXISTS recommenders_contact_stored AFTER INSERT ON contacts BEGIN
      UPDATE recommenders SET name = NEW.name WHERE contactId = NEW.id;
    END;
  `);
}

/**
 * For a migration that adds a column: a database upgraded from the version
 * before lacks it, but one built by `buildBaseSchema` and stamped with an
 * older version, as the schema tests do, already has it.
 */
function addColumnIfMissing(
  db: Database.Database,
  table: string,
  column: string,
  definition: string,
): void {
  const columns = db.prepare(`SELECT name FROM pragma_table_info(?)`).all(table) as Array<{
    name: string;
  }>;
  if (columns.some((row) => row.name === column)) return;
  db.exec(`ALTER TABLE ${table} ADD COLUMN ${column} ${definition}`);
}

/**
 * Brings an existing database up to LATEST_SCHEMA_VERSION, tracked in
 * PRAGMA user_version. Each migration runs in its own transaction with
 * its version stamp, so a failure leaves the database at the last
 * version that completed and stops the server.
 *
 * `targetVersion` (optional) stops the ladder at a specific version
 * rather than running all the way to LATEST, so a test can check one
 * migration against a database built at the version before it.
 *
 * MIGRATION-AUTHORING CONVENTION: the entry for version N evolves a
 * database from version N-1 to N, numbered on from
 * BASELINE_SCHEMA_VERSION. It may assume the v_(N-1) schema is already
 * in place. Migrations should NOT construct missing tables from
 * scratch; that's `buildBaseSchema`'s job, and a migration that quietly
 * creates what it expected to find hides a broken upgrade. Use
 * `CREATE TABLE IF NOT EXISTS` only for *new* tables the migration is
 * itself introducing. `buildBaseSchema` gets the same change, so a
 * fresh install and an upgraded one end with the same schema.
 */
export function applyMigrations(db: Database.Database, targetVersion?: number) {
  const version = db.pragma("user_version", { simple: true }) as number;
  console.log(`[DB] Current schema version: ${version}`);

  const migrations: Record<number, (db: Database.Database) => void> = {
    // Household Sources and Search for Matches become each profile's
    // setting instead of the account's (docs/backlog/household-sources.md).
    // The account's values become every profile's, and the household list
    // joined that way is dated to now. The profiles' own lists were kept
    // while the account shared one, so leaving brings each back.
    48: (db) => {
      addColumnIfMissing(db, "profiles", "useHouseholdSources", "INTEGER NOT NULL DEFAULT 0");
      addColumnIfMissing(db, "profiles", "householdJoinedAt", "INTEGER");
      addColumnIfMissing(db, "profiles", "searchForMatches", "INTEGER NOT NULL DEFAULT 1");
      const settings = db
        .prepare(
          "SELECT accountId, key, value FROM account_settings WHERE key IN ('householdSources', 'enableAI')",
        )
        .all() as Array<{ accountId: string; key: string; value: string | null }>;
      for (const { accountId, key, value } of settings) {
        if (key === "householdSources" && value === "true") {
          db.prepare(
            "UPDATE profiles SET useHouseholdSources = 1, householdJoinedAt = ? WHERE accountId = ?",
          ).run(Date.now(), accountId);
        }
        if (key === "enableAI" && value === "false") {
          db.prepare("UPDATE profiles SET searchForMatches = 0 WHERE accountId = ?").run(accountId);
        }
      }
      db.exec("DELETE FROM account_settings WHERE key IN ('householdSources', 'enableAI')");
      // The household list exists only while a profile uses it.
      db.exec(`
        DELETE FROM sources WHERE profileId = '__household__' AND NOT EXISTS (
          SELECT 1 FROM profiles WHERE accountId = sources.userId AND useHouseholdSources = 1
        )
      `);
    },
  };

  const versions = Object.keys(migrations).map(Number);
  if (
    versions.length !== LATEST_SCHEMA_VERSION - BASELINE_SCHEMA_VERSION ||
    versions.some((v) => v <= BASELINE_SCHEMA_VERSION || v > LATEST_SCHEMA_VERSION)
  ) {
    throw new Error(
      `[DB] The migrations must be numbered ${BASELINE_SCHEMA_VERSION + 1} to ` +
        `LATEST_SCHEMA_VERSION (${LATEST_SCHEMA_VERSION}). Bump LATEST_SCHEMA_VERSION whenever you add a migration.`,
    );
  }

  if (version < BASELINE_SCHEMA_VERSION) {
    throw new Error(
      `[DB] This database is at schema version ${version}, from before MyTV's first public ` +
        `release, and can't be upgraded. Move it aside to start with a new database.`,
    );
  }

  const ceiling = targetVersion ?? LATEST_SCHEMA_VERSION;
  if (ceiling < BASELINE_SCHEMA_VERSION || ceiling > LATEST_SCHEMA_VERSION) {
    throw new Error(
      `[DB] applyMigrations targetVersion=${ceiling} is out of range ` +
        `(${BASELINE_SCHEMA_VERSION}..${LATEST_SCHEMA_VERSION}).`,
    );
  }

  if (version < ceiling) {
    console.log(`[DB] Migrating from version ${version} to ${ceiling}...`);
    for (let i = version + 1; i <= ceiling; i++) {
      try {
        db.transaction(() => {
          migrations[i](db);
          db.pragma(`user_version = ${i}`);
        })();
        console.log(`[DB] Successfully applied migration v${i}`);
      } catch (err) {
        console.error(`[DB] Critical: Migration v${i} failed!`, err);
        throw err; // Stop server if migration fails
      }
    }
  }
}
