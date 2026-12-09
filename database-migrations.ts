/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import crypto from "crypto";
import Database from "better-sqlite3";
import { matchFriendByName, recommenderId } from "./src/lib/recommenders";
import { convertedStatus } from "./src/lib/showStatus";
import { getCaughtUpRecord, hasAiredSeasonData } from "./src/lib/utils";
import type { Show } from "./src/lib/types";
import { convertAcceptNotes, splitRecommenderNames } from "./src/lib/recommenderConversion";

/**
 * The current schema version. Bump this when you add a migration
 * below. The runtime assertion in `applyMigrations` will throw if
 * this constant gets out of sync with the migrations dict — that's
 * the footgun this constant is here to catch.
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
 */
export const LATEST_SCHEMA_VERSION = 47;

/**
 * Instants are stored as INTEGER UTC epoch milliseconds (see
 * docs/decisions.md). Calendar dates such as `lastAiredDate` stay
 * `YYYY-MM-DD` text because they name a day, not a moment.
 *
 * Timestamp columns default to this expression so an insert that
 * omits the column still stores a number. SQLite cannot change a
 * column default in place, which is why migration 20 rebuilds the
 * tables instead of altering them.
 */
const NOW_MS = "(CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))";

const SQLITE_DATETIME = /^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}(\.\d+)?$/;
const ZONELESS_ISO = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?$/;

/**
 * Converts a schema-19-or-older timestamp to epoch milliseconds.
 * Before v20 timestamps were text in two shapes: SQLite
 * CURRENT_TIMESTAMP ("2026-11-01 00:01:12") and ISO-8601 with a zone.
 * Both were UTC; zone-less values are read as UTC too, because JS
 * would otherwise read them as server-local time. Throws on anything
 * unrecognizable so the migration stops instead of storing a wrong
 * time.
 */
export function legacyTimestampToEpochMs(value: unknown): number | null {
  if (value === null || value === undefined || value === "") return null;
  if (typeof value === "number" && Number.isFinite(value)) return Math.round(value);
  if (typeof value !== "string") {
    throw new Error(`Unrecognized timestamp: ${JSON.stringify(value)}`);
  }
  let text = value.trim();
  if (SQLITE_DATETIME.test(text)) text = `${text.replace(" ", "T")}Z`;
  else if (ZONELESS_ISO.test(text)) text = `${text}Z`;
  const ms = Date.parse(text);
  if (Number.isNaN(ms)) throw new Error(`Unrecognized timestamp: ${JSON.stringify(value)}`);
  return ms;
}

// Field names that held timestamps in schema-19 rows and sync
// payloads. Frozen with migration 20: later timestamp fields are
// numeric from the start and never need converting.
const V19_TIMESTAMP_FIELDS = [
  "createdAt",
  "updatedAt",
  "lastWatchedAt",
  "suspendedAt",
  "receivedAt",
  "sentAt",
  "lastSeenAt",
  "deletedAt",
  "appliedAt",
] as const;

/**
 * Returns a copy of a schema-19-or-older row or payload object with
 * its top-level timestamp fields converted to epoch milliseconds.
 * Nested objects (such as `tmdbData`) are left alone: they hold TMDB
 * calendar dates, not MyTV timestamps.
 */
export function convertLegacyTimestampFields<T extends Record<string, unknown>>(row: T): T {
  const converted: Record<string, unknown> = { ...row };
  for (const field of V19_TIMESTAMP_FIELDS) {
    if (field in converted) converted[field] = legacyTimestampToEpochMs(converted[field]);
  }
  return converted as T;
}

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
      createdAt INTEGER NOT NULL DEFAULT ${NOW_MS}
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

function addColumnIfMissing(
  db: Database.Database,
  table: string,
  column: string,
  definition: string,
): void {
  const tableInfo = db.prepare(`PRAGMA table_info(${table})`).all() as Array<{ name: string }>;
  if (tableInfo.some((entry) => entry.name === column)) return;
  db.prepare(`ALTER TABLE ${table} ADD COLUMN ${column} ${definition}`).run();
}

/**
 * Lightweight migration helper for SQLite.
 * Uses PRAGMA user_version to track schema version.
 *
 * `targetVersion` (optional) lets the caller stop the ladder at a
 * specific version rather than running all the way to LATEST, so a
 * test can check one migration against a database built at the
 * version before it. Defaults to LATEST when omitted (the normal
 * live-DB case).
 *
 * MIGRATION-AUTHORING CONVENTION: each entry in `migrations` below
 * evolves a database from version N-1 to version N. It may assume
 * the v_(N-1) schema is already in place from the prior entries in
 * this ladder. Migrations should NOT try to construct missing tables
 * from scratch; that's `buildBaseSchema`'s job, and a migration that
 * quietly creates what it expected to find hides a broken upgrade.
 * Use `CREATE TABLE IF NOT EXISTS` only for *new* tables the
 * migration is itself introducing.
 */
export function applyMigrations(db: Database.Database, targetVersion?: number) {
  // Get current version
  const version = db.pragma("user_version", { simple: true }) as number;
  console.log(`[DB] Current schema version: ${version}`);

  const migrations: Record<number, (db: Database.Database) => void> = {
    1: (db) => {
      // Baseline schema is handled by server.ts core table creation.
      // version 1 ensures all expected columns exist in 'shows'
      const tableInfo: any = db.prepare("PRAGMA table_info(shows)").all();
      const columns = tableInfo.map((col: any) => col.name);

      const expectedColumns = [
        { name: "isArchived", type: "BOOLEAN DEFAULT 0" },
        { name: "lastAcknowledgedEpisode", type: "TEXT" },
        { name: "rating", type: "INTEGER" },
        { name: "comments", type: "TEXT" },
        { name: "lastAiredDate", type: "TEXT" },
        { name: "totalSeasons", type: "INTEGER" },
        { name: "totalEpisodes", type: "INTEGER" },
        { name: "tmdbData", type: "TEXT" },
        { name: "lastWatchedAt", type: "DATETIME" },
        { name: "createdAt", type: "DATETIME" },
      ];

      for (const col of expectedColumns) {
        if (!columns.includes(col.name)) {
          console.log(`[DB] Migration v1: Adding column '${col.name}' to 'shows'`);
          db.prepare(`ALTER TABLE shows ADD COLUMN ${col.name} ${col.type}`).run();

          // If we just added createdAt, let's populate it for existing rows
          if (col.name === "createdAt") {
            db.prepare(
              "UPDATE shows SET createdAt = CURRENT_TIMESTAMP WHERE createdAt IS NULL",
            ).run();
          }
        }
      }
    },
    2: (db) => {
      // Ensure sources table doesn't have the problematic profiles FK constraint
      // (This was interfering with profile deletion in some environments)
      try {
        const fkList: any = db.prepare("PRAGMA foreign_key_list(sources)").all();
        const hasProfileFK = fkList.some((fk: any) => fk.table === "profiles");

        if (hasProfileFK) {
          console.log("[DB] Migration v2: Removing FOREIGN KEY from sources...");
          const oldSources = db.prepare("SELECT * FROM sources").all() as any[];
          db.prepare("DROP TABLE sources").run();
          db.prepare(
            `
            CREATE TABLE sources (
              id TEXT PRIMARY KEY,
              userId TEXT,
              name TEXT NOT NULL,
              type TEXT NOT NULL,
              isActive BOOLEAN DEFAULT 1,
              networkName TEXT,
              updatedAt DATETIME DEFAULT CURRENT_TIMESTAMP
            )
          `,
          ).run();

          if (oldSources.length > 0) {
            const insert = db.prepare(
              "INSERT INTO sources (id, userId, name, type, isActive, networkName, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?)",
            );
            for (const row of oldSources) {
              insert.run(
                row.id,
                row.userId,
                row.name,
                row.type,
                row.isActive,
                row.networkName,
                row.updatedAt,
              );
            }
          }
        }
      } catch (e) {
        console.error("[DB] Migration v2 failed:", e);
      }
    },
    3: (db) => {
      // Add missing columns to recommendations table if they don't exist
      const tableInfo: any = db.prepare("PRAGMA table_info(recommendations)").all();
      const columns = tableInfo.map((col: any) => col.name);

      const expectedColumns = [
        { name: "tmdbId", type: "INTEGER" },
        { name: "posterUrl", type: "TEXT" },
      ];

      for (const col of expectedColumns) {
        if (!columns.includes(col.name)) {
          console.log(`[DB] Migration v3: Adding column '${col.name}' to 'recommendations'`);
          db.prepare(`ALTER TABLE recommendations ADD COLUMN ${col.name} ${col.type}`).run();
        }
      }
    },
    4: (db) => {
      const tableInfo: any = db.prepare("PRAGMA table_info(profiles)").all();
      const columns = tableInfo.map((col: any) => col.name);

      if (!columns.includes("accountId")) {
        console.log(`[DB] Migration v4: Adding column 'accountId' to 'profiles'`);
        db.prepare(`ALTER TABLE profiles ADD COLUMN accountId TEXT DEFAULT 'local'`).run();
      }
    },
    5: (db) => {
      console.log(
        "[DB] Migration v5: Adding profileId to tables and fixing userId/accountId relationship",
      );
      const tablesToAddProfileId = ["shows", "sources", "recommendations", "network_preferences"];

      for (const table of tablesToAddProfileId) {
        const tableInfo: any = db.prepare(`PRAGMA table_info(${table})`).all();
        const columns = tableInfo.map((col: any) => col.name);
        if (!columns.includes("profileId")) {
          db.prepare(`ALTER TABLE ${table} ADD COLUMN profileId TEXT`).run();
        }
      }

      // Rows whose userId is actually a profile ID move that id into
      // profileId and take the `local` account.
      const profiles = db.prepare("SELECT id FROM profiles").all() as any[];
      const profileIds = profiles.map((p) => p.id);

      if (profileIds.length > 0) {
        for (const table of tablesToAddProfileId) {
          const placeholders = profileIds.map(() => "?").join(",");
          // Set profileId to what userId was, and change userId to 'local'
          db.prepare(
            `UPDATE ${table} SET profileId = userId, userId = 'local' WHERE userId IN (${placeholders})`,
          ).run(...profileIds);
        }
        // Also ensure those profiles have accountId = 'local'
        db.prepare(
          `UPDATE profiles SET accountId = 'local' WHERE accountId IS NULL OR accountId = ''`,
        ).run();
      }
    },
    6: (db) => {
      // Rename `contacts.profileId` to `contacts.friendProfileId`.
      // Every other table's `profileId` column means "the owner's
      // profile this row belongs to" — but on contacts it's actually
      // "the friend's profile id" (the sender, when a share bundle
      // arrives). The overload was confusing enough that several
      // server routes had to comment around it. The new name says
      // what it actually is.
      const tableInfo: any = db.prepare("PRAGMA table_info(contacts)").all();
      const columns = tableInfo.map((col: any) => col.name);
      if (columns.includes("profileId") && !columns.includes("friendProfileId")) {
        console.log("[DB] Migration v6: renaming contacts.profileId -> contacts.friendProfileId");
        db.prepare("ALTER TABLE contacts RENAME COLUMN profileId TO friendProfileId").run();
      }
    },
    7: (db) => {
      const tableInfo: any = db.prepare("PRAGMA table_info(sources)").all();
      const columns = tableInfo.map((col: any) => col.name);
      if (!columns.includes("suspendedAt")) {
        console.log("[DB] Migration v7: Adding column 'suspendedAt' to 'sources'");
        db.prepare("ALTER TABLE sources ADD COLUMN suspendedAt DATETIME").run();
      }
    },
    8: (db) => {
      console.log(
        "[DB] Migration v8: Adding received_recommendations and sent_recommendations tables",
      );
      db.prepare(
        `
        CREATE TABLE IF NOT EXISTS received_recommendations (
          id TEXT PRIMARY KEY,
          userId TEXT NOT NULL,
          profileId TEXT NOT NULL,
          tmdbId INTEGER,
          contactId TEXT NOT NULL,
          receivedAt DATETIME DEFAULT CURRENT_TIMESTAMP
        )
      `,
      ).run();
      db.prepare(
        `
        CREATE TABLE IF NOT EXISTS sent_recommendations (
          recommendationId TEXT NOT NULL,
          contactId TEXT NOT NULL,
          sentAt DATETIME DEFAULT CURRENT_TIMESTAMP,
          PRIMARY KEY (recommendationId, contactId)
        )
      `,
      ).run();
      db.prepare(
        `
        CREATE TABLE IF NOT EXISTS pending_recommendations (
          id TEXT PRIMARY KEY,
          senderProfileId TEXT NOT NULL,
          recipientProfileId TEXT NOT NULL,
          recommendationIds TEXT NOT NULL,
          sentAt DATETIME DEFAULT CURRENT_TIMESTAMP,
          status TEXT DEFAULT 'pending'
        )
      `,
      ).run();
      db.prepare(
        `
        CREATE INDEX IF NOT EXISTS idx_received_recommendations_user ON received_recommendations (userId)
      `,
      ).run();
      // sent_recommendations is keyed (recommendationId, contactId);
      // its only lookup filters by recommendationId, which the PK
      // already covers — no extra index needed.
      db.prepare(
        `
        CREATE INDEX IF NOT EXISTS idx_pending_recommendations_recipient ON pending_recommendations (recipientProfileId)
      `,
      ).run();
    },
    9: (db) => {
      const tableInfo = db.prepare("PRAGMA table_info(sources)").all() as Array<{ name: string }>;
      const columns = tableInfo.map((col) => col.name);
      if (!columns.includes("aliasForSourceId")) {
        console.log("[DB] Migration v9: Adding column 'aliasForSourceId' to 'sources'");
        db.prepare("ALTER TABLE sources ADD COLUMN aliasForSourceId TEXT").run();
      }
      if (!columns.includes("providedBySourceId")) {
        console.log("[DB] Migration v9: Adding column 'providedBySourceId' to 'sources'");
        db.prepare("ALTER TABLE sources ADD COLUMN providedBySourceId TEXT").run();
      }
    },
    10: (db) => {
      // account_settings: account-scoped key/value storage. The first
      // tenant is the household-vs-profile sources flag, but the table
      // is intentionally generic so other account-level preferences
      // (enableAI, showRecommendations, ...) can move here too without
      // another migration. Values are JSON-encoded so booleans, numbers,
      // and small structured values all coexist.
      console.log("[DB] Migration v10: Adding account_settings table");
      db.prepare(
        `
        CREATE TABLE IF NOT EXISTS account_settings (
          accountId TEXT NOT NULL,
          key TEXT NOT NULL,
          value TEXT,
          updatedAt DATETIME DEFAULT CURRENT_TIMESTAMP,
          PRIMARY KEY (accountId, key)
        )
      `,
      ).run();
    },
    11: (db) => {
      // instance: server-wide singleton row carrying a per-database
      // GUID. Used by backups so that restoring a backup from a
      // different system can be flagged with a "this looks like it
      // came from a different MyTV install" warning. The row is
      // populated lazily by `server/instance.ts:getInstanceId()` on
      // first use; we only create the table here so a fresh install
      // doesn't have to worry about a missing-table error.
      //
      // The PRIMARY KEY on a constant column (`singleton`) enforces
      // that there can only ever be one row.
      console.log("[DB] Migration v11: Adding instance table");
      db.prepare(
        `
        CREATE TABLE IF NOT EXISTS instance (
          singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
          instanceId TEXT NOT NULL,
          createdAt DATETIME DEFAULT CURRENT_TIMESTAMP
        )
      `,
      ).run();
    },
    12: (db) => {
      // Move contacts from account-scope to profile-scope. Friends
      // belong to a person, not a household — so each profile gets
      // its own friends list.
      //
      // Backfill rule: for each existing contact row in an account
      // with N profiles, produce N rows (one per profile, fresh UUID
      // per copy, same name/friendProfileId/secret). This preserves
      // current access — nobody loses a friend they were previously
      // sharing — at the cost of "this is the same person on each
      // profile" no longer being a single row. That's the new model:
      // each profile maintains its friends independently.
      const tableInfo = db.prepare("PRAGMA table_info(contacts)").all() as Array<{ name: string }>;
      const columns = tableInfo.map((col) => col.name);
      if (columns.includes("profileId")) return;

      console.log("[DB] Migration v12: Adding contacts.profileId + backfilling per profile");
      db.prepare("ALTER TABLE contacts ADD COLUMN profileId TEXT").run();

      const oldContacts = db.prepare("SELECT * FROM contacts").all() as Array<{
        id: string;
        userId: string;
        name: string;
        friendProfileId: string | null;
        secret: string | null;
        updatedAt: string;
      }>;

      const profilesByAccount = new Map<string, string[]>();
      const allProfiles = db.prepare("SELECT id, accountId FROM profiles").all() as Array<{
        id: string;
        accountId: string;
      }>;
      for (const p of allProfiles) {
        const list = profilesByAccount.get(p.accountId) ?? [];
        list.push(p.id);
        profilesByAccount.set(p.accountId, list);
      }

      // Generate UUIDs without depending on `crypto` at the top of
      // the migrations module — keep the migration file dependency-
      // light.
      const uuid = () =>
        "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, (c) => {
          const r = (Math.random() * 16) | 0;
          const v = c === "x" ? r : (r & 0x3) | 0x8;
          return v.toString(16);
        });

      const insert = db.prepare(
        "INSERT INTO contacts (id, userId, profileId, name, friendProfileId, secret, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?)",
      );
      const deleteOld = db.prepare("DELETE FROM contacts WHERE id = ?");

      for (const c of oldContacts) {
        const profileIds = profilesByAccount.get(c.userId) ?? [];
        if (profileIds.length === 0) {
          // Orphan contact — no profile in its account. Leave it
          // with NULL profileId; it won't surface in any UI but
          // also won't be silently destroyed.
          continue;
        }
        deleteOld.run(c.id);
        for (const pid of profileIds) {
          insert.run(uuid(), c.userId, pid, c.name, c.friendProfileId, c.secret, c.updatedAt);
        }
      }

      // Replace the old (userId-only) index with one that matches
      // the new query pattern. The PK on `id` still serves point
      // lookups; this index serves the per-profile listing.
      db.prepare("DROP INDEX IF EXISTS idx_contacts_user").run();
      db.prepare("CREATE INDEX IF NOT EXISTS idx_contacts_profile ON contacts (profileId)").run();
    },
    13: (db) => {
      // sync_operations is the optional household sync-server's
      // append-only transport log. Devices can push locally generated
      // operations and later pull everything after their last sequence
      // cursor. Domain application is intentionally separate: this
      // table records durable intent first, then local/server appliers
      // can consume it idempotently by operationId.
      console.log("[DB] Migration v13: Adding sync_operations table");
      db.prepare(
        `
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
          createdAt TEXT NOT NULL,
          receivedAt DATETIME DEFAULT CURRENT_TIMESTAMP,
          appliedAt TEXT,
          requestMethod TEXT,
          requestUrl TEXT
        )
      `,
      ).run();
      db.prepare(
        "CREATE INDEX IF NOT EXISTS idx_sync_operations_profile_sequence ON sync_operations (accountId, profileId, sequence)",
      ).run();
      db.prepare(
        "CREATE INDEX IF NOT EXISTS idx_sync_operations_device_sequence ON sync_operations (deviceId, sequence)",
      ).run();
    },
    14: (db) => {
      // sync_devices tracks the devices attached to each profile and
      // gives each one a durable pull cursor. A self-contained app can
      // still run without ever registering here; this table exists
      // only when the optional household sync server is present.
      console.log("[DB] Migration v14: Adding sync_devices table");
      db.prepare(
        `
        CREATE TABLE IF NOT EXISTS sync_devices (
          deviceId TEXT NOT NULL,
          accountId TEXT NOT NULL,
          profileId TEXT NOT NULL,
          name TEXT,
          lastPulledSequence INTEGER DEFAULT 0,
          createdAt DATETIME DEFAULT CURRENT_TIMESTAMP,
          updatedAt DATETIME DEFAULT CURRENT_TIMESTAMP,
          lastSeenAt DATETIME DEFAULT CURRENT_TIMESTAMP,
          PRIMARY KEY (deviceId, accountId, profileId)
        )
      `,
      ).run();
      db.prepare(
        "CREATE INDEX IF NOT EXISTS idx_sync_devices_profile ON sync_devices (accountId, profileId, lastSeenAt DESC)",
      ).run();
    },
    15: (db) => {
      // recommendations gain an updatedAt column so sync can use the
      // same last-write-wins rules as shows, sources, and contacts.
      // Older databases backfill from createdAt, preserving the most
      // recent known edit time without inventing a separate clock.
      console.log("[DB] Migration v15: Adding recommendations.updatedAt");
      db.prepare("ALTER TABLE recommendations ADD COLUMN updatedAt DATETIME").run();
      db.prepare(
        "UPDATE recommendations SET updatedAt = COALESCE(updatedAt, createdAt, CURRENT_TIMESTAMP)",
      ).run();
    },
    16: (db) => {
      // Profile names are user-facing labels, not identity. Native
      // clients can create profiles while offline, and those names
      // may overlap with profiles created on the server or another
      // device. These origin columns let the UI disambiguate same-
      // named profiles while preserving the stable profile id as the
      // system identity.
      console.log("[DB] Migration v16: Adding profile origin metadata");
      addColumnIfMissing(db, "profiles", "originKind", "TEXT NOT NULL DEFAULT 'server'");
      addColumnIfMissing(db, "profiles", "originDeviceId", "TEXT");
      addColumnIfMissing(db, "profiles", "originDeviceName", "TEXT");
      db.prepare("UPDATE profiles SET originKind = COALESCE(originKind, 'server')").run();
    },
    17: (db) => {
      // Sync conflict handling is moving from whole-row timestamp
      // comparison toward per-concern optimistic concurrency. Sources
      // get the first version buckets because household source sync
      // needs to distinguish availability edits from name/details or
      // alias/provider relationship edits.
      console.log("[DB] Migration v17: Adding source concern versions");
      addColumnIfMissing(db, "sources", "detailsVersion", "INTEGER NOT NULL DEFAULT 1");
      addColumnIfMissing(db, "sources", "availabilityVersion", "INTEGER NOT NULL DEFAULT 1");
      addColumnIfMissing(db, "sources", "relationshipVersion", "INTEGER NOT NULL DEFAULT 1");
      db.prepare("UPDATE sources SET detailsVersion = COALESCE(detailsVersion, 1)").run();
      db.prepare("UPDATE sources SET availabilityVersion = COALESCE(availabilityVersion, 1)").run();
      db.prepare("UPDATE sources SET relationshipVersion = COALESCE(relationshipVersion, 1)").run();
    },
    18: (db) => {
      // Shows now track watched-progress as a versioned concern so
      // offline devices can say which progress state their edit was
      // based on. The server owns this counter and bumps it only for
      // current season/episode changes.
      console.log("[DB] Migration v18: Adding show progress versions");
      addColumnIfMissing(db, "shows", "progressVersion", "INTEGER NOT NULL DEFAULT 1");
      db.prepare("UPDATE shows SET progressVersion = COALESCE(progressVersion, 1)").run();
    },
    19: (db) => {
      // Deletes are remembered independently from the live product
      // rows so older devices cannot resurrect a row by replaying an
      // old create/update after another device has removed it.
      console.log("[DB] Migration v19: Adding sync tombstones");
      db.prepare(
        `
        CREATE TABLE IF NOT EXISTS sync_tombstones (
          accountId TEXT NOT NULL,
          profileId TEXT NOT NULL,
          entityType TEXT NOT NULL,
          entityId TEXT NOT NULL,
          deletedAt TEXT NOT NULL,
          operationId TEXT,
          PRIMARY KEY (accountId, profileId, entityType, entityId)
        )
      `,
      ).run();
      db.prepare(
        "CREATE INDEX IF NOT EXISTS idx_sync_tombstones_profile ON sync_tombstones (accountId, profileId, deletedAt DESC)",
      ).run();
    },
    20: (db) => {
      // Timestamps become INTEGER UTC epoch milliseconds. Before this
      // they were text in two shapes, SQLite CURRENT_TIMESTAMP with no
      // zone marker and ISO-8601, and JS read the zone-less shape as
      // server-local time. Sync conflict checks then saw server-edited
      // rows as hours in the future and rejected device edits.
      //
      // SQLite cannot change a column's type affinity or default in
      // place, so each table with a timestamp is rebuilt: rename,
      // create the new shape, copy with conversion, drop the old one.
      // The table definitions are frozen here rather than taken from
      // buildBaseSchema, which keeps evolving with later versions.
      console.log("[DB] Migration v20: Converting timestamps to epoch milliseconds");
      const v20Tables: Record<string, string> = {
        profiles: `
          CREATE TABLE profiles (
            id TEXT PRIMARY KEY,
            accountId TEXT DEFAULT 'local',
            name TEXT NOT NULL,
            avatar TEXT,
            originKind TEXT NOT NULL DEFAULT 'server',
            originDeviceId TEXT,
            originDeviceName TEXT,
            createdAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))
          )
        `,
        shows: `
          CREATE TABLE shows (
            id TEXT PRIMARY KEY,
            userId TEXT NOT NULL,
            profileId TEXT,
            title TEXT NOT NULL,
            service TEXT,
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
            comments TEXT,
            lastWatchedAt INTEGER,
            createdAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
            updatedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))
          )
        `,
        sources: `
          CREATE TABLE sources (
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
            updatedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))
          )
        `,
        recommendations: `
          CREATE TABLE recommendations (
            id TEXT PRIMARY KEY,
            userId TEXT NOT NULL,
            profileId TEXT,
            title TEXT NOT NULL,
            recommender TEXT,
            notes TEXT,
            service TEXT,
            tmdbId INTEGER,
            posterUrl TEXT,
            createdAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
            updatedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))
          )
        `,
        contacts: `
          CREATE TABLE contacts (
            id TEXT PRIMARY KEY,
            userId TEXT NOT NULL,
            profileId TEXT,
            name TEXT NOT NULL,
            friendProfileId TEXT,
            secret TEXT,
            updatedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))
          )
        `,
        network_preferences: `
          CREATE TABLE network_preferences (
            userId TEXT NOT NULL,
            profileId TEXT,
            networkName TEXT NOT NULL,
            serviceName TEXT NOT NULL,
            updatedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
            PRIMARY KEY (userId, networkName)
          )
        `,
        received_recommendations: `
          CREATE TABLE received_recommendations (
            id TEXT PRIMARY KEY,
            userId TEXT NOT NULL,
            profileId TEXT NOT NULL,
            tmdbId INTEGER,
            contactId TEXT NOT NULL,
            receivedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))
          )
        `,
        sent_recommendations: `
          CREATE TABLE sent_recommendations (
            recommendationId TEXT NOT NULL,
            contactId TEXT NOT NULL,
            sentAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
            PRIMARY KEY (recommendationId, contactId)
          )
        `,
        pending_recommendations: `
          CREATE TABLE pending_recommendations (
            id TEXT PRIMARY KEY,
            senderProfileId TEXT NOT NULL,
            recipientProfileId TEXT NOT NULL,
            recommendationIds TEXT NOT NULL,
            sentAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
            status TEXT DEFAULT 'pending'
          )
        `,
        account_settings: `
          CREATE TABLE account_settings (
            accountId TEXT NOT NULL,
            key TEXT NOT NULL,
            value TEXT,
            updatedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
            PRIMARY KEY (accountId, key)
          )
        `,
        instance: `
          CREATE TABLE instance (
            singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
            instanceId TEXT NOT NULL,
            createdAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))
          )
        `,
        sync_operations: `
          CREATE TABLE sync_operations (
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
            receivedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
            appliedAt INTEGER,
            requestMethod TEXT,
            requestUrl TEXT
          )
        `,
        sync_devices: `
          CREATE TABLE sync_devices (
            deviceId TEXT NOT NULL,
            accountId TEXT NOT NULL,
            profileId TEXT NOT NULL,
            name TEXT,
            lastPulledSequence INTEGER DEFAULT 0,
            createdAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
            updatedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
            lastSeenAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
            PRIMARY KEY (deviceId, accountId, profileId)
          )
        `,
        sync_tombstones: `
          CREATE TABLE sync_tombstones (
            accountId TEXT NOT NULL,
            profileId TEXT NOT NULL,
            entityType TEXT NOT NULL,
            entityId TEXT NOT NULL,
            deletedAt INTEGER NOT NULL,
            operationId TEXT,
            PRIMARY KEY (accountId, profileId, entityType, entityId)
          )
        `,
      };
      const v20Indexes = [
        "CREATE INDEX IF NOT EXISTS idx_shows_user_updated ON shows (userId, updatedAt DESC)",
        "CREATE INDEX IF NOT EXISTS idx_shows_user_status ON shows (userId, status)",
        "CREATE INDEX IF NOT EXISTS idx_shows_user_archived ON shows (userId, isArchived)",
        "CREATE INDEX IF NOT EXISTS idx_recommendations_user ON recommendations (userId, createdAt DESC)",
        "CREATE INDEX IF NOT EXISTS idx_received_recommendations_user ON received_recommendations (userId)",
        "CREATE INDEX IF NOT EXISTS idx_pending_recommendations_recipient ON pending_recommendations (recipientProfileId)",
        "CREATE INDEX IF NOT EXISTS idx_contacts_profile ON contacts (profileId)",
        "CREATE INDEX IF NOT EXISTS idx_sources_user ON sources (userId)",
        "CREATE INDEX IF NOT EXISTS idx_sync_operations_profile_sequence ON sync_operations (accountId, profileId, sequence)",
        "CREATE INDEX IF NOT EXISTS idx_sync_operations_device_sequence ON sync_operations (deviceId, sequence)",
        "CREATE INDEX IF NOT EXISTS idx_sync_devices_profile ON sync_devices (accountId, profileId, lastSeenAt DESC)",
        "CREATE INDEX IF NOT EXISTS idx_sync_tombstones_profile ON sync_tombstones (accountId, profileId, deletedAt DESC)",
      ];
      const requiredColumns: Record<string, string[]> = {};
      const timestampColumns: Record<string, string[]> = {};
      const migrationNow = Date.now();

      db.function("mytv_legacy_epoch_ms", { deterministic: true }, (value: unknown) =>
        legacyTimestampToEpochMs(value),
      );

      for (const [table, createSql] of Object.entries(v20Tables)) {
        const oldColumns = (
          db.prepare(`PRAGMA table_info(${table})`).all() as Array<{ name: string }>
        ).map((column) => column.name);
        db.prepare(`ALTER TABLE ${table} RENAME TO ${table}__v19`).run();
        db.prepare(createSql).run();
        const newColumns = db.prepare(`PRAGMA table_info(${table})`).all() as Array<{
          name: string;
          type: string;
          notnull: number;
        }>;
        const newColumnNames = new Set(newColumns.map((column) => column.name));
        const dropped = oldColumns.filter((column) => !newColumnNames.has(column));
        if (dropped.length > 0) {
          // A column the v20 shape doesn't know would be lost silently.
          throw new Error(`Migration v20: ${table} has unexpected columns ${dropped.join(", ")}`);
        }
        timestampColumns[table] = newColumns
          .filter((column) => column.type === "INTEGER" && column.name.endsWith("At"))
          .map((column) => column.name);
        requiredColumns[table] = newColumns
          .filter((column) => column.notnull)
          .map((column) => column.name);

        const selectList = oldColumns.map((column) => {
          if (!timestampColumns[table].includes(column)) return column;
          const converted = `mytv_legacy_epoch_ms(${column})`;
          // A required timestamp that was NULL gets the migration time
          // rather than failing the whole upgrade.
          return requiredColumns[table].includes(column)
            ? `COALESCE(${converted}, ${migrationNow})`
            : converted;
        });
        db.prepare(
          `INSERT INTO ${table} (${oldColumns.join(", ")}) SELECT ${selectList.join(", ")} FROM ${table}__v19`,
        ).run();
        db.prepare(`DROP TABLE ${table}__v19`).run();
      }

      // The sync log is replayed to devices, so its payloads must use
      // the same numbers as the rows they describe.
      const operations = db
        .prepare("SELECT sequence, payload FROM sync_operations WHERE payload IS NOT NULL")
        .all() as Array<{ sequence: number; payload: string }>;
      const updatePayload = db.prepare("UPDATE sync_operations SET payload = ? WHERE sequence = ?");
      for (const operation of operations) {
        const parsed: unknown = JSON.parse(operation.payload);
        if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) continue;
        const converted = convertLegacyTimestampFields(parsed as Record<string, unknown>);
        updatePayload.run(JSON.stringify(converted), operation.sequence);
      }

      for (const createIndex of v20Indexes) db.prepare(createIndex).run();
    },
    21: (db) => {
      // Each profile's share secret moves from browser storage to the
      // profile row, so every client of the profile encrypts share
      // codes with the same key. Browser copies are not imported: every
      // profile gets a new secret, and contacts holding a friend's old
      // secret are deleted because they can no longer open that
      // friend's codes. Contacts without a secret (named recommenders)
      // stay. Each delete is logged for sync, with a tombstone, so
      // devices drop the contact too and cannot push it back.
      console.log("[DB] Migration v21: Adding profile share secrets");
      addColumnIfMissing(db, "profiles", "shareSecret", "TEXT");

      const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
      const newSecret = () =>
        Array.from({ length: 8 }, () => alphabet[crypto.randomInt(alphabet.length)]).join("");
      const setSecret = db.prepare("UPDATE profiles SET shareSecret = ? WHERE id = ?");
      const profileIds = db.prepare("SELECT id FROM profiles").all() as Array<{ id: string }>;
      for (const { id } of profileIds) setSecret.run(newSecret(), id);

      const contacts = db
        .prepare(
          "SELECT id, userId, profileId FROM contacts WHERE secret IS NOT NULL AND TRIM(secret) != ''",
        )
        .all() as Array<{ id: string; userId: string; profileId: string | null }>;
      const now = Date.now();
      const insertOperation = db.prepare(`
        INSERT INTO sync_operations (operationId, accountId, profileId, deviceId, entityType, entityId, action, payload, createdAt, appliedAt)
        VALUES (?, ?, ?, '__server__', 'contact', ?, 'delete', ?, ?, ?)
      `);
      const insertTombstone = db.prepare(`
        INSERT OR REPLACE INTO sync_tombstones (accountId, profileId, entityType, entityId, deletedAt, operationId)
        VALUES (?, ?, 'contact', ?, ?, ?)
      `);
      const deleteContact = db.prepare("DELETE FROM contacts WHERE id = ?");
      for (const contact of contacts) {
        deleteContact.run(contact.id);
        if (!contact.profileId) continue;
        const operationId = crypto.randomUUID();
        const payload = JSON.stringify({
          id: contact.id,
          profileId: contact.profileId,
          updatedAt: now,
        });
        insertOperation.run(
          operationId,
          contact.userId,
          contact.profileId,
          contact.id,
          payload,
          now,
          now,
        );
        insertTombstone.run(contact.userId, contact.profileId, contact.id, now, operationId);
      }
    },
    22: (db) => {
      // The received record ("this friend sent me this show") is matched
      // by the friend's profile id, which travels in every share code,
      // rather than the contact row id, which changes when a friend is
      // re-added with a new secret. The title lets shows without a TMDB
      // id match too. Rows whose contact is gone keep a null friend id
      // and simply never match.
      console.log("[DB] Migration v22: Keying received recommendations by friend profile");
      addColumnIfMissing(db, "received_recommendations", "friendProfileId", "TEXT");
      addColumnIfMissing(db, "received_recommendations", "title", "TEXT");
      db.prepare(
        `
        UPDATE received_recommendations
        SET friendProfileId = (
          SELECT c.friendProfileId FROM contacts c WHERE c.id = received_recommendations.contactId
        )
        WHERE friendProfileId IS NULL
      `,
      ).run();
      db.prepare(
        "CREATE INDEX IF NOT EXISTS idx_received_recommendations_profile ON received_recommendations (profileId, friendProfileId)",
      ).run();
    },
    23: (db) => {
      // A recommendation keeps the TMDB details it was last shown with
      // (year, seasons, rating), like a show's tmdbData, instead of each
      // client asking TMDB every time a card appears. Existing rows start
      // empty and fill the first time their card is shown.
      console.log("[DB] Migration v23: Storing TMDB details on recommendations");
      addColumnIfMissing(db, "recommendations", "tmdbData", "TEXT");
    },
    24: (db) => {
      // A restore or wipe on the server raises the generation of what it
      // replaced: a profile's data, or the household source list. A
      // device that synced against an older generation is holding data
      // the server dropped, so it reloads or keeps its copy apart rather
      // than syncing on top (server/services/syncGenerations.ts).
      console.log("[DB] Migration v24: Adding sync generations");
      db.prepare(
        `
        CREATE TABLE IF NOT EXISTS sync_generations (
          accountId TEXT NOT NULL,
          scopeId TEXT NOT NULL,
          generation INTEGER NOT NULL,
          updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS},
          PRIMARY KEY (accountId, scopeId)
        )
      `,
      ).run();
    },
    25: (db) => {
      // Network preferences remembered which service the user picked for
      // a TV network. A show's service is now suggested from the
      // profile's own sources and their mapping (suggestServices in
      // src/lib/sourceGraph.ts), so the saved picks are dropped.
      console.log("[DB] Migration v25: Dropping network preferences");
      db.prepare("DROP TABLE IF EXISTS network_preferences").run();
    },
    26: (db) => {
      // A household send is deleted once accepted or declined, so every
      // row is waiting and the status column goes. Handled rows were read
      // by nothing.
      console.log("[DB] Migration v26: Dropping handled household sends");
      db.prepare("DELETE FROM pending_recommendations WHERE status IS NOT 'pending'").run();
      db.prepare("ALTER TABLE pending_recommendations DROP COLUMN status").run();
    },
    27: (db) => {
      // How far each profile's sync log has been purged. A device whose
      // cursor is older missed changes that are gone (the gap rule in
      // server/routes/sync.ts). It cannot be read from the log itself,
      // because purging usually empties it.
      console.log("[DB] Migration v27: Adding sync log floors");
      db.prepare(
        `
        CREATE TABLE IF NOT EXISTS sync_log_floors (
          accountId TEXT NOT NULL,
          profileId TEXT NOT NULL,
          purgedThroughSequence INTEGER NOT NULL,
          updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS},
          PRIMARY KEY (accountId, profileId)
        )
      `,
      ).run();
    },
    28: (db) => {
      // When each user-edited field of a show, recommendation or friend
      // was last edited, so the newest edit wins field by field rather
      // than for the whole row (server/services/fieldEdits.ts). Kept apart
      // from the rows so backups, which export rows whole, do not carry
      // it. Existing rows start with no times: any edit replaces a field
      // whose last edit is unknown.
      console.log("[DB] Migration v28: Adding sync field edit times");
      db.prepare(
        `
        CREATE TABLE IF NOT EXISTS sync_field_edits (
          profileId TEXT NOT NULL,
          entityType TEXT NOT NULL,
          entityId TEXT NOT NULL,
          field TEXT NOT NULL,
          editedAt INTEGER NOT NULL,
          PRIMARY KEY (profileId, entityType, entityId, field)
        );
      `,
      ).run();
    },
    29: (db) => {
      // The sent record ("I sent this friend this show"), one row per show
      // per tagged friend per send, synced as the `sent` entity (see
      // _Avoiding repeat sends_ in docs/architecture.md). The old table
      // was keyed by show and contact ids, which vanish with the show or
      // the friend, and nothing read it, so it is recreated empty.
      console.log("[DB] Migration v29: Recreating the sent record by friend profile and show");
      db.exec(`
        DROP TABLE IF EXISTS sent_recommendations;
        CREATE TABLE sent_recommendations (
          id TEXT PRIMARY KEY,
          userId TEXT NOT NULL,
          profileId TEXT NOT NULL,
          friendProfileId TEXT NOT NULL,
          tmdbId INTEGER,
          title TEXT NOT NULL,
          sentAt INTEGER NOT NULL DEFAULT ${NOW_MS}
        );
        CREATE INDEX IF NOT EXISTS idx_sent_recommendations_profile ON sent_recommendations (profileId, friendProfileId);
      `);
    },
    30: (db) => {
      // A profile's picture becomes two fields, its initials and color,
      // drawn by the clients (src/lib/profileAvatar.ts), replacing a
      // DiceBear image URL behind the image proxy. Both are read out of
      // the URL: `seed` was the initials or the whole name, and initials
      // that match the name's own are left null so a rename updates them.
      // The rules here are frozen copies, not imports, so later changes to
      // the live ones cannot change what this migration did. The cached
      // images go with the next cache sweep, which no longer counts them.
      console.log("[DB] Migration v30: Replacing profile avatar URLs with initials and color");
      addColumnIfMissing(db, "profiles", "initials", "TEXT");
      addColumnIfMissing(db, "profiles", "color", "TEXT");
      const columns = db.prepare("PRAGMA table_info(profiles)").all() as Array<{ name: string }>;
      if (!columns.some((column) => column.name === "avatar")) return;

      const fromName = (name: string) => {
        const words = name.trim().split(/\s+/).filter(Boolean);
        if (words.length === 0) return "?";
        const first = Array.from(words[0])[0];
        const last = words.length > 1 ? Array.from(words[words.length - 1])[0] : "";
        return (first + last).toUpperCase();
      };
      const pictureFrom = (avatar: string | null, name: string) => {
        let seed: string | null = null;
        let color: string | null = null;
        try {
          const proxied = avatar?.includes("/api/image-proxy")
            ? new URLSearchParams(avatar.split("?")[1]).get("url")
            : avatar;
          if (proxied) {
            const params = new URL(proxied).searchParams;
            seed = params.get("seed");
            color = params.get("backgroundColor");
          }
        } catch {
          // Not a URL: the profile keeps the default picture.
        }
        const typed = seed?.trim().toUpperCase() ?? "";
        const initials =
          typed && Array.from(typed).length <= 2 && typed !== fromName(name) ? typed : null;
        return {
          initials,
          color: color && /^[0-9a-f]{6}$/i.test(color) ? color.toLowerCase() : "283593",
        };
      };

      const update = db.prepare("UPDATE profiles SET initials = ?, color = ? WHERE id = ?");
      const rows = db.prepare("SELECT id, name, avatar FROM profiles").all() as Array<{
        id: string;
        name: string;
        avatar: string | null;
      }>;
      for (const row of rows) {
        const picture = pictureFrom(row.avatar, row.name);
        update.run(picture.initials, picture.color, row.id);
      }
      db.exec("ALTER TABLE profiles DROP COLUMN avatar");
    },
    31: (db) => {
      // Household sends carry their shows rather than the sender's show
      // ids, because a private profile's shows are not on the server; and
      // private profiles are registered by identity so they can send and
      // receive. Waiting sends keep the shows their ids still name, and a
      // send left with none goes.
      console.log("[DB] Migration v31: Household sends carry their shows; private profiles");
      db.exec(`
        CREATE TABLE pending_recommendations_new (
          id TEXT PRIMARY KEY,
          senderProfileId TEXT NOT NULL,
          recipientProfileId TEXT NOT NULL,
          shows TEXT NOT NULL,
          sentAt INTEGER NOT NULL DEFAULT ${NOW_MS}
        );
        INSERT INTO pending_recommendations_new (id, senderProfileId, recipientProfileId, shows, sentAt)
        SELECT id, senderProfileId, recipientProfileId, shows, sentAt FROM (
          SELECT pr.id, pr.senderProfileId, pr.recipientProfileId, pr.sentAt,
            (SELECT json_group_array(json_object('title', s.title, 'service', s.service, 'tmdbId', s.tmdbId, 'posterUrl', s.posterUrl))
             FROM (SELECT s.* FROM json_each(pr.recommendationIds) j
                   JOIN shows s ON s.id = j.value AND s.profileId = pr.senderProfileId
                   ORDER BY j.key) s) AS shows
          FROM pending_recommendations pr
        ) WHERE shows != '[]';
        DROP TABLE pending_recommendations;
        ALTER TABLE pending_recommendations_new RENAME TO pending_recommendations;
        CREATE INDEX IF NOT EXISTS idx_pending_recommendations_recipient ON pending_recommendations (recipientProfileId);

        CREATE TABLE IF NOT EXISTS private_profiles (
          id TEXT PRIMARY KEY,
          accountId TEXT NOT NULL DEFAULT 'local',
          name TEXT NOT NULL,
          initials TEXT,
          color TEXT,
          originDeviceName TEXT,
          registeredAt INTEGER NOT NULL DEFAULT ${NOW_MS}
        );
      `);
    },
    32: (db) => {
      // Ratings move from 5 points to 3 (src/lib/showRating.ts): 1-2 become
      // 1, 3 becomes 2 and 4-5 become 3, and unrated stays unrated. Shows
      // gain the "Suggest to others" flag. The sync log is replayed to
      // devices, so its show payloads are converted too; Flutter's local
      // database version 9 converts the device's own copies the same way.
      console.log("[DB] Migration v32: Ratings out of 3; Suggest to others");
      addColumnIfMissing(db, "shows", "suggestToOthers", "INTEGER NOT NULL DEFAULT 0");
      const toThreePoint = (rating: unknown): number | null => {
        if (typeof rating !== "number" || !Number.isFinite(rating)) return null;
        if (rating >= 4) return 3;
        if (rating >= 3) return 2;
        if (rating >= 1) return 1;
        return rating === 0 ? 0 : null;
      };
      db.function("v32_three_point_rating", (rating: unknown) => toThreePoint(rating));
      db.exec("UPDATE shows SET rating = v32_three_point_rating(rating) WHERE rating IS NOT NULL");

      const operations = db
        .prepare(
          "SELECT sequence, payload FROM sync_operations WHERE entityType = 'show' AND payload IS NOT NULL",
        )
        .all() as Array<{ sequence: number; payload: string }>;
      const updatePayload = db.prepare("UPDATE sync_operations SET payload = ? WHERE sequence = ?");
      for (const operation of operations) {
        const parsed: unknown = JSON.parse(operation.payload);
        if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) continue;
        const payload = parsed as Record<string, unknown>;
        if (payload.rating === undefined || payload.rating === null) continue;
        payload.rating = toThreePoint(payload.rating);
        updatePayload.run(JSON.stringify(payload), operation.sequence);
      }
    },
    33: (db) => {
      // Who recommended a show or recommendation becomes one table of rows
      // that sync (src/lib/recommenders.ts), replacing two link tables that
      // only the server wrote and nothing read. Links that still point at a
      // show or recommendation and at a friend of the same profile move
      // across with the friend's name; the rest are orphans, or hold a
      // sender's profile id rather than a contact id, and are dropped.
      // Devices receive the moved rows in the snapshot pass after their
      // next sync. The id rule is copied here, not imported, so a later
      // change to it cannot change what this migration did.
      console.log("[DB] Migration v33: Recommender rows");
      db.exec(`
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
        CREATE INDEX IF NOT EXISTS idx_recommenders_parent ON recommenders (profileId, parentKind, parentId);
        CREATE INDEX IF NOT EXISTS idx_recommenders_contact ON recommenders (contactId);
      `);
      const tables = new Set(
        (
          db.prepare("SELECT name FROM sqlite_master WHERE type = 'table'").all() as Array<{
            name: string;
          }>
        ).map((table) => table.name),
      );
      const now = Date.now();
      if (tables.has("show_recommenders")) {
        db.prepare(
          `
          INSERT OR IGNORE INTO recommenders (id, userId, profileId, parentKind, parentId, contactId, name, createdAt)
          SELECT 'show:' || s.id || ':contact:' || c.id, s.userId, s.profileId, 'show', s.id, c.id, c.name, ?
          FROM show_recommenders link
          JOIN shows s ON s.id = link.showId AND s.profileId IS NOT NULL
          JOIN contacts c ON c.id = link.contactId AND c.profileId = s.profileId
        `,
        ).run(now);
      }
      if (tables.has("recommendation_recommenders")) {
        db.prepare(
          `
          INSERT OR IGNORE INTO recommenders (id, userId, profileId, parentKind, parentId, contactId, name, createdAt)
          SELECT 'recommendation:' || r.id || ':contact:' || c.id, r.userId, r.profileId, 'recommendation', r.id, c.id, c.name, ?
          FROM recommendation_recommenders link
          JOIN recommendations r ON r.id = link.recommendationId AND r.profileId IS NOT NULL
          JOIN contacts c ON c.id = link.contactId AND c.profileId = r.profileId
        `,
        ).run(now);
      }
      db.exec(`
        DROP TABLE IF EXISTS show_recommenders;
        DROP TABLE IF EXISTS recommendation_recommenders;
      `);
      createRecommenderTriggers(db);
    },
    34: (db) => {
      // Recommenders kept as text become recommender rows: a
      // recommendation's free-text recommender, and the "Recommended by"
      // line Accept wrote into a show's notes, which comes out of the
      // notes with the quotes around the recommendation's notes
      // (src/lib/recommenderConversion.ts). A name links to a friend when
      // exactly one friend of the profile has it. Row ids are derived, so a
      // person an import already recorded is the same row. Show payloads
      // in the sync log are converted too, so a device replaying them does
      // not bring the line back; Flutter's local database version 11
      // converts the device's own rows the same way. The free-text column
      // is then dropped.
      console.log("[DB] Migration v34: Recommenders kept as text become rows");
      const contactsOf = new Map<string, Array<{ id: string; name: string }>>();
      const friendsOf = (profileId: string) => {
        if (!contactsOf.has(profileId)) {
          contactsOf.set(
            profileId,
            db
              .prepare("SELECT id, name FROM contacts WHERE profileId = ?")
              .all(profileId) as Array<{
              id: string;
              name: string;
            }>,
          );
        }
        return contactsOf.get(profileId)!;
      };
      const insert = db.prepare(
        `INSERT OR IGNORE INTO recommenders (id, userId, profileId, parentKind, parentId, contactId, name, createdAt)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
      );
      const addRows = (
        parent: { id: string; userId: string; profileId: string; createdAt: number },
        parentKind: "show" | "recommendation",
        names: string[],
      ) => {
        for (const name of names) {
          const friend = matchFriendByName(name, friendsOf(parent.profileId));
          insert.run(
            recommenderId(parentKind, parent.id, friend?.id ?? null, friend?.name ?? name),
            parent.userId,
            parent.profileId,
            parentKind,
            parent.id,
            friend?.id ?? null,
            friend?.name ?? name,
            parent.createdAt,
          );
        }
      };

      const columns = db.prepare("PRAGMA table_info(recommendations)").all() as Array<{
        name: string;
      }>;
      if (columns.some((column) => column.name === "recommender")) {
        const recs = db
          .prepare(
            "SELECT id, userId, profileId, createdAt, recommender FROM recommendations WHERE profileId IS NOT NULL AND recommender IS NOT NULL",
          )
          .all() as Array<{
          id: string;
          userId: string;
          profileId: string;
          createdAt: number;
          recommender: string;
        }>;
        for (const rec of recs) {
          addRows(rec, "recommendation", splitRecommenderNames(rec.recommender));
        }
        db.exec("ALTER TABLE recommendations DROP COLUMN recommender");
      }

      const shows = db
        .prepare(
          "SELECT id, userId, profileId, createdAt, comments FROM shows WHERE profileId IS NOT NULL AND comments LIKE 'Recommended by %'",
        )
        .all() as Array<{
        id: string;
        userId: string;
        profileId: string;
        createdAt: number;
        comments: string;
      }>;
      const updateComments = db.prepare("UPDATE shows SET comments = ? WHERE id = ?");
      for (const show of shows) {
        const converted = convertAcceptNotes(show.comments);
        if (converted.names.length === 0) continue;
        addRows(show, "show", converted.names);
        updateComments.run(converted.comments, show.id);
      }

      const operations = db
        .prepare(
          "SELECT sequence, payload FROM sync_operations WHERE entityType = 'show' AND payload LIKE '%Recommended by %'",
        )
        .all() as Array<{ sequence: number; payload: string }>;
      const updatePayload = db.prepare("UPDATE sync_operations SET payload = ? WHERE sequence = ?");
      for (const operation of operations) {
        const parsed: unknown = JSON.parse(operation.payload);
        if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) continue;
        const payload = parsed as Record<string, unknown>;
        if (typeof payload.comments !== "string") continue;
        const converted = convertAcceptNotes(payload.comments);
        if (converted.names.length === 0) continue;
        payload.comments = converted.comments;
        updatePayload.run(JSON.stringify(payload), operation.sequence);
      }
    },
    35: (db) => {
      // Titles are TV or movies (src/lib/titleIdentity.ts). Every title so
      // far is TV: the column default gives rows that, and the shows a
      // household send carries are marked here. Flutter's local database
      // version 12 adds the same columns.
      console.log("[DB] Migration v35: Media type");
      const definition = "TEXT NOT NULL DEFAULT 'tv' CHECK (mediaType IN ('tv', 'movie'))";
      for (const table of [
        "shows",
        "recommendations",
        "received_recommendations",
        "sent_recommendations",
      ]) {
        addColumnIfMissing(db, table, "mediaType", definition);
      }
      const sends = db.prepare("SELECT id, shows FROM pending_recommendations").all() as Array<{
        id: string;
        shows: string;
      }>;
      const updateSend = db.prepare("UPDATE pending_recommendations SET shows = ? WHERE id = ?");
      for (const send of sends) {
        const shows: unknown = JSON.parse(send.shows);
        if (!Array.isArray(shows)) continue;
        updateSend.run(
          JSON.stringify(shows.map((show) => ({ ...show, mediaType: "tv" }))),
          send.id,
        );
      }
    },
    36: (db) => {
      // When a refresh found a movie newly available on one of the
      // profile's sources, for its NEW strip (src/lib/movieAvailability.ts).
      // Flutter keeps it in the show's rawJson, so needs no upgrade.
      console.log("[DB] Migration v36: Movie availableSince");
      addColumnIfMissing(db, "shows", "availableSince", "INTEGER");
    },
    37: (db) => {
      // Show status is what the user decided, with want-to-watch, and caught
      // up is worked out (src/lib/showStatus.ts). Flutter's local database
      // version 13 converts the device's own copies the same way, so this
      // leaves updatedAt alone and records no field edit.
      console.log("[DB] Migration v37: Want to Watch");
      const shows = db
        .prepare(
          "SELECT id, status, isArchived, mediaType, currentSeason, currentEpisode, lastWatchedAt, tmdbData FROM shows",
        )
        .all() as Show[];
      const update = db.prepare("UPDATE shows SET status = ? WHERE id = ?");
      for (const show of shows) {
        const status = convertedStatus({
          ...show,
          isArchived: !!show.isArchived,
          isMovie: show.mediaType === "movie",
          hasAired: hasAiredSeasonData(show),
        });
        if (status !== show.status) update.run(status, show.id);
      }
    },
    38: (db) => {
      // Marks on single episodes, the exceptions to a show's position
      // (src/lib/episodeMarks.ts). Flutter's local database version 14 adds
      // the same table. No show has any yet.
      console.log("[DB] Migration v38: Episode marks");
      db.exec(`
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
        CREATE INDEX IF NOT EXISTS idx_episode_marks_profile ON episode_marks (profileId, showId);
      `);
      createEpisodeMarkTriggers(db);
    },
    39: (db) => {
      // A position in season 0 becomes marks on the specials up to it, and the
      // show starts at S1 (src/lib/episodeMarks.ts). Flutter's local database
      // version 15 converts the device's own copies the same way, so this
      // leaves updatedAt and progressVersion alone and records no edit.
      console.log("[DB] Migration v39: Season 0 positions");
      const shows = db
        .prepare(
          "SELECT id, userId, profileId, currentEpisode, updatedAt FROM shows WHERE currentSeason < 1",
        )
        .all() as any[];
      const insert = db.prepare(
        `INSERT OR IGNORE INTO episode_marks
           (id, userId, profileId, showId, seasonNumber, episodeNumber, state, updatedAt)
         VALUES (?, ?, ?, ?, 0, ?, 'watched', ?)`,
      );
      for (const show of shows) {
        const last = Math.min(show.currentEpisode ?? 0, 1000);
        for (let episode = 1; episode <= last; episode++) {
          insert.run(
            `${show.id}:0:${episode}`,
            show.userId,
            show.profileId,
            show.id,
            episode,
            show.updatedAt ?? 0,
          );
        }
        db.prepare("UPDATE shows SET currentSeason = 1, currentEpisode = 0 WHERE id = ?").run(
          show.id,
        );
      }
    },
    40: () => {
      // Added a show's startedAt, which decided the specials that counted.
      // Specials stopped depending on it, and migration 42 drops it, so a
      // database that never had it gets nothing here.
      console.log("[DB] Migration v40: (show startedAt, since removed)");
    },
    41: (db) => {
      // Every unwatched special counts, whenever it aired, and a caught-up
      // show sets them aside by recording the newest thing that has aired
      // (getCaughtUpRecord in src/lib/utils.ts). A show with no regular
      // episode left records it now, so none comes back for specials it
      // already had. Flutter's local database version 17 does the same to the
      // device's own copies, so this leaves updatedAt alone and records no
      // edit.
      console.log("[DB] Migration v41: Specials set aside");
      const shows = db
        .prepare("SELECT * FROM shows WHERE mediaType = 'tv' AND tmdbData IS NOT NULL")
        .all() as Show[];
      const marksOf = db.prepare(
        "SELECT seasonNumber, episodeNumber, state FROM episode_marks WHERE showId = ?",
      );
      const update = db.prepare("UPDATE shows SET lastAcknowledgedEpisode = ? WHERE id = ?");
      for (const show of shows) {
        const marks = marksOf.all(show.id) as Show["marks"];
        const acknowledged = getCaughtUpRecord({ ...show, marks });
        if (acknowledged !== undefined && acknowledged !== show.lastAcknowledgedEpisode) {
          update.run(acknowledged, show.id);
        }
      }
    },
    42: (db) => {
      // A show's startedAt, from migration 40, which no rule reads since
      // every unwatched special counts. Flutter's local database version 18
      // drops its copies.
      console.log("[DB] Migration v42: Drop show startedAt");
      const columns = db.prepare("PRAGMA table_info(shows)").all() as Array<{ name: string }>;
      if (columns.some((column) => column.name === "startedAt")) {
        db.exec("ALTER TABLE shows DROP COLUMN startedAt");
      }
    },
    43: (db) => {
      // Whether the user is going through a show's specials, so they are not
      // set aside (src/lib/utils.ts). No show is yet. Flutter keeps it in the
      // show's rawJson, so needs no upgrade.
      console.log("[DB] Migration v43: Show watchingSpecials");
      addColumnIfMissing(db, "shows", "watchingSpecials", "INTEGER NOT NULL DEFAULT 0");
    },
    44: (db) => {
      // Share codes are readable with an integrity hash rather than
      // encrypted (server/services/share.ts), so profiles have no share
      // secret and friends keep none. Flutter's local database version 19
      // clears its copies.
      console.log("[DB] Migration v44: Drop share secrets");
      const drop = (table: string, column: string) => {
        const columns = db.prepare(`PRAGMA table_info(${table})`).all() as Array<{ name: string }>;
        if (columns.some((c) => c.name === column)) {
          db.exec(`ALTER TABLE ${table} DROP COLUMN ${column}`);
        }
      };
      drop("profiles", "shareSecret");
      drop("contacts", "secret");
    },
    45: (db) => {
      // A friend added by name alone on a phone was saved as a friend with
      // the owner's own profile id: the sync applier read the operation's
      // profileId, which is the owner, as an old name for friendProfileId.
      // No profile is its own friend, so those become name-only friends
      // again. Flutter's local database version 20 clears its copies.
      console.log("[DB] Migration v45: Name-only friends saved as yourself");
      db.exec("UPDATE contacts SET friendProfileId = NULL WHERE friendProfileId = profileId");
    },
    46: (db) => {
      // The fingerprint of the Caddy root certificate devices were given, so
      // a new one is noticed (server/caddyRootChange.ts). Server only.
      console.log("[DB] Migration v46: Remembered Caddy root certificate");
      addColumnIfMissing(db, "instance", "caddyRootSha256", "TEXT");
    },
    47: (db) => {
      // Each start of the server, numbered, so a device can tell when the
      // database was put back from a copy older than a run it synced
      // during (server/serverStarts.ts).
      console.log("[DB] Migration v47: Server starts");
      db.exec(`
        CREATE TABLE IF NOT EXISTS server_starts (
          number INTEGER PRIMARY KEY,
          id TEXT NOT NULL,
          startedAt INTEGER NOT NULL DEFAULT ${NOW_MS}
        )
      `);
    },
  };

  const highestKnownVersion = Object.keys(migrations).length;
  if (highestKnownVersion !== LATEST_SCHEMA_VERSION) {
    throw new Error(
      `[DB] LATEST_SCHEMA_VERSION (${LATEST_SCHEMA_VERSION}) is out of sync with the migrations dict (${highestKnownVersion} entries). ` +
        `Bump LATEST_SCHEMA_VERSION whenever you add a migration.`,
    );
  }

  const ceiling = targetVersion ?? LATEST_SCHEMA_VERSION;
  if (ceiling < 0 || ceiling > LATEST_SCHEMA_VERSION) {
    throw new Error(
      `[DB] applyMigrations targetVersion=${ceiling} is out of range (0..${LATEST_SCHEMA_VERSION}).`,
    );
  }

  if (version < ceiling) {
    console.log(`[DB] Migrating from version ${version} to ${ceiling}...`);
    for (let i = version + 1; i <= ceiling; i++) {
      if (migrations[i]) {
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
}
