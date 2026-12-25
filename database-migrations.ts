/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import Database from "better-sqlite3";
import { parseTitleDetails, titleFieldsFromDetails, withEpisodesFrom } from "./server/titleDetails";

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
export const LATEST_SCHEMA_VERSION = 56;

/**
 * Instants are stored as INTEGER UTC epoch milliseconds (see
 * server/timestamps.ts). Calendar dates such as `lastAiredDate` stay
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
      name TEXT NOT NULL,
      initials TEXT,
      color TEXT,
      ownerKind TEXT NOT NULL DEFAULT 'server',
      ownerDeviceId TEXT,
      ownerDeviceName TEXT,
      createdAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      useHouseholdSources INTEGER NOT NULL DEFAULT 0,
      householdJoinedAt INTEGER,
      searchForMatches INTEGER NOT NULL DEFAULT 1
    );

    CREATE TABLE IF NOT EXISTS shows (
      id TEXT PRIMARY KEY,
      profileId TEXT,
      title TEXT NOT NULL,
      service TEXT,
      mediaType TEXT NOT NULL DEFAULT 'tv' CHECK (mediaType IN ('tv', 'movie')),
      tmdbId INTEGER,
      currentSeason INTEGER DEFAULT 1,
      currentEpisode INTEGER DEFAULT 0,
      progressVersion INTEGER NOT NULL DEFAULT 1,
      status TEXT DEFAULT 'watching',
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
      profileId TEXT,
      title TEXT NOT NULL,
      notes TEXT,
      service TEXT,
      mediaType TEXT NOT NULL DEFAULT 'tv' CHECK (mediaType IN ('tv', 'movie')),
      tmdbId INTEGER,
      createdAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS}
    );

    CREATE TABLE IF NOT EXISTS titles (
      mediaType TEXT NOT NULL CHECK (mediaType IN ('tv', 'movie')),
      tmdbId INTEGER NOT NULL,
      title TEXT,
      posterUrl TEXT,
      nextEpisodeReleaseDate TEXT,
      lastAiredDate TEXT,
      totalSeasons INTEGER,
      totalEpisodes INTEGER,
      tmdbData TEXT,
      watchRegion TEXT,
      fetchedAt INTEGER,
      PRIMARY KEY (mediaType, tmdbId)
    );

    CREATE TABLE IF NOT EXISTS contacts (
      id TEXT PRIMARY KEY,
      profileId TEXT,
      name TEXT NOT NULL,
      friendProfileId TEXT,
      updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS}
    );

    CREATE TABLE IF NOT EXISTS recommenders (
      id TEXT PRIMARY KEY,
      profileId TEXT NOT NULL,
      parentKind TEXT NOT NULL,
      parentId TEXT NOT NULL,
      contactId TEXT,
      name TEXT NOT NULL,
      createdAt INTEGER NOT NULL DEFAULT ${NOW_MS}
    );

    CREATE TABLE IF NOT EXISTS episode_marks (
      id TEXT PRIMARY KEY,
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
      name TEXT NOT NULL,
      initials TEXT,
      color TEXT,
      ownerDeviceName TEXT,
      takenLocalBy TEXT,
      registeredAt INTEGER NOT NULL DEFAULT ${NOW_MS}
    );

    CREATE TABLE IF NOT EXISTS private_household_users (
      privateProfileId TEXT NOT NULL,
      deviceId TEXT NOT NULL,
      PRIMARY KEY (privateProfileId, deviceId)
    );

    CREATE TABLE IF NOT EXISTS instance (
      singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
      instanceId TEXT NOT NULL,
      createdAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      caddyRootSha256 TEXT,
      releaseCheckEnabled INTEGER NOT NULL DEFAULT 0,
      releaseCheckedAt INTEGER,
      latestRelease TEXT
    );

    CREATE TABLE IF NOT EXISTS sync_operations (
      sequence INTEGER PRIMARY KEY AUTOINCREMENT,
      operationId TEXT NOT NULL UNIQUE,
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
      profileId TEXT NOT NULL,
      name TEXT,
      lastPulledSequence INTEGER DEFAULT 0,
      createdAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      lastSeenAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      PRIMARY KEY (deviceId, profileId)
    );

    CREATE TABLE IF NOT EXISTS sync_tombstones (
      profileId TEXT NOT NULL,
      entityType TEXT NOT NULL,
      entityId TEXT NOT NULL,
      deletedAt INTEGER NOT NULL,
      operationId TEXT,
      mergedInto TEXT,
      PRIMARY KEY (profileId, entityType, entityId)
    );

    CREATE TABLE IF NOT EXISTS combined_copies (
      id INTEGER PRIMARY KEY,
      profileId TEXT NOT NULL,
      entityType TEXT NOT NULL,
      removedId TEXT NOT NULL,
      keptId TEXT NOT NULL,
      combinedAt INTEGER NOT NULL,
      removedCopy TEXT NOT NULL,
      keptCopy TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS sync_generations (
      scopeId TEXT NOT NULL,
      generation INTEGER NOT NULL,
      updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      PRIMARY KEY (scopeId)
    );

    CREATE TABLE IF NOT EXISTS sync_log_floors (
      profileId TEXT NOT NULL,
      purgedThroughSequence INTEGER NOT NULL,
      updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS},
      PRIMARY KEY (profileId)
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

    CREATE INDEX IF NOT EXISTS idx_shows_profile ON shows (profileId, updatedAt DESC);
    CREATE INDEX IF NOT EXISTS idx_shows_title ON shows (mediaType, tmdbId);
    CREATE INDEX IF NOT EXISTS idx_recommendations_title ON recommendations (mediaType, tmdbId);
    CREATE INDEX IF NOT EXISTS idx_recommendations_profile ON recommendations (profileId, createdAt DESC);
    CREATE INDEX IF NOT EXISTS idx_received_recommendations_profile ON received_recommendations (profileId, friendProfileId);
    CREATE INDEX IF NOT EXISTS idx_sent_recommendations_profile ON sent_recommendations (profileId, friendProfileId);
    CREATE INDEX IF NOT EXISTS idx_pending_recommendations_recipient ON pending_recommendations (recipientProfileId);
    CREATE INDEX IF NOT EXISTS idx_contacts_profile ON contacts (profileId);
    CREATE INDEX IF NOT EXISTS idx_sources_profile ON sources (profileId);
    CREATE INDEX IF NOT EXISTS idx_sync_operations_profile_sequence ON sync_operations (profileId, sequence);
    CREATE INDEX IF NOT EXISTS idx_sync_operations_device_sequence ON sync_operations (deviceId, sequence);
    CREATE INDEX IF NOT EXISTS idx_sync_devices_profile ON sync_devices (profileId, lastSeenAt DESC);
    CREATE INDEX IF NOT EXISTS idx_sync_tombstones_profile ON sync_tombstones (profileId, deletedAt DESC);
    CREATE INDEX IF NOT EXISTS idx_recommenders_parent ON recommenders (profileId, parentKind, parentId);
    CREATE INDEX IF NOT EXISTS idx_recommenders_contact ON recommenders (contactId);
    CREATE INDEX IF NOT EXISTS idx_episode_marks_profile ON episode_marks (profileId, showId);
  `);
  createRecommenderTriggers(db);
  createEpisodeMarkTriggers(db);
  createTitleTriggers(db);
}

/**
 * A title (server/titles.ts) goes with the last show or recommendation that
 * uses it, whether that row is deleted or given another TMDB id, for the
 * reasons given for recommenders below. A migration that rebuilds `shows` or
 * `recommendations` must call this again.
 */
export function createTitleTriggers(db: Database.Database): void {
  const uses = (table: string) =>
    `SELECT 1 FROM ${table} WHERE mediaType = OLD.mediaType AND tmdbId = OLD.tmdbId`;
  for (const table of ["shows", "recommendations"]) {
    for (const [name, event] of [
      ["deleted", "DELETE"],
      ["changed", "UPDATE OF tmdbId"],
    ]) {
      db.exec(`
        CREATE TRIGGER IF NOT EXISTS titles_${table}_${name} AFTER ${event} ON ${table}
        WHEN OLD.tmdbId IS NOT NULL BEGIN
          DELETE FROM titles WHERE mediaType = OLD.mediaType AND tmdbId = OLD.tmdbId
            AND NOT EXISTS (${uses("shows")})
            AND NOT EXISTS (${uses("recommendations")});
        END;
      `);
    }
  }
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
    // setting instead of the account's.
    // The account's values become every profile's, and the household list
    // joined that way is dated to now. The profiles' own lists were kept
    // while the account shared one, so leaving brings each back.
    48: (db) => {
      db.exec(`
        ALTER TABLE profiles ADD COLUMN useHouseholdSources INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE profiles ADD COLUMN householdJoinedAt INTEGER;
        ALTER TABLE profiles ADD COLUMN searchForMatches INTEGER NOT NULL DEFAULT 1;
      `);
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
    // The `local` account goes: every row's `accountId` and
    // `userId`, the indexes they led, and the account settings, whose one
    // setting nothing could change. The sync log's payloads lose the fields
    // too, so old shapes never travel. Tables whose primary key held the
    // account are rebuilt; their rows all had the same account, so none
    // collide.
    49: (db) => {
      db.exec(`
        DROP INDEX IF EXISTS idx_shows_user_updated;
        DROP INDEX IF EXISTS idx_shows_user_status;
        DROP INDEX IF EXISTS idx_shows_user_archived;
        DROP INDEX IF EXISTS idx_recommendations_user;
        DROP INDEX IF EXISTS idx_received_recommendations_user;
        DROP INDEX IF EXISTS idx_sources_user;
        DROP INDEX IF EXISTS idx_sync_operations_profile_sequence;
        DROP INDEX IF EXISTS idx_sync_devices_profile;
        DROP INDEX IF EXISTS idx_sync_tombstones_profile;
        DROP TABLE account_settings;
      `);
      for (const table of [
        "shows",
        "sources",
        "recommendations",
        "contacts",
        "recommenders",
        "episode_marks",
        "received_recommendations",
        "sent_recommendations",
      ]) {
        db.exec(`ALTER TABLE ${table} DROP COLUMN userId`);
      }
      for (const table of ["profiles", "private_profiles", "sync_operations"]) {
        db.exec(`ALTER TABLE ${table} DROP COLUMN accountId`);
      }
      const rebuild = (table: string, columns: string, definition: string) => {
        db.exec(`
          CREATE TABLE ${table}_new (${definition});
          INSERT INTO ${table}_new (${columns}) SELECT ${columns} FROM ${table};
          DROP TABLE ${table};
          ALTER TABLE ${table}_new RENAME TO ${table};
        `);
      };
      rebuild(
        "sync_devices",
        "deviceId, profileId, name, lastPulledSequence, createdAt, updatedAt, lastSeenAt",
        `deviceId TEXT NOT NULL,
         profileId TEXT NOT NULL,
         name TEXT,
         lastPulledSequence INTEGER DEFAULT 0,
         createdAt INTEGER NOT NULL DEFAULT ${NOW_MS},
         updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS},
         lastSeenAt INTEGER NOT NULL DEFAULT ${NOW_MS},
         PRIMARY KEY (deviceId, profileId)`,
      );
      rebuild(
        "sync_tombstones",
        "profileId, entityType, entityId, deletedAt, operationId",
        `profileId TEXT NOT NULL,
         entityType TEXT NOT NULL,
         entityId TEXT NOT NULL,
         deletedAt INTEGER NOT NULL,
         operationId TEXT,
         PRIMARY KEY (profileId, entityType, entityId)`,
      );
      rebuild(
        "sync_generations",
        "scopeId, generation, updatedAt",
        `scopeId TEXT NOT NULL,
         generation INTEGER NOT NULL,
         updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS},
         PRIMARY KEY (scopeId)`,
      );
      rebuild(
        "sync_log_floors",
        "profileId, purgedThroughSequence, updatedAt",
        `profileId TEXT NOT NULL,
         purgedThroughSequence INTEGER NOT NULL,
         updatedAt INTEGER NOT NULL DEFAULT ${NOW_MS},
         PRIMARY KEY (profileId)`,
      );
      db.exec(`
        CREATE INDEX idx_shows_profile ON shows (profileId, updatedAt DESC);
        CREATE INDEX idx_recommendations_profile ON recommendations (profileId, createdAt DESC);
        CREATE INDEX idx_sources_profile ON sources (profileId);
        CREATE INDEX idx_sync_operations_profile_sequence ON sync_operations (profileId, sequence);
        CREATE INDEX idx_sync_devices_profile ON sync_devices (profileId, lastSeenAt DESC);
        CREATE INDEX idx_sync_tombstones_profile ON sync_tombstones (profileId, deletedAt DESC);
        UPDATE sync_operations SET payload = json_remove(payload, '$.userId', '$.accountId')
        WHERE json_valid(payload) AND json_type(payload) = 'object';
      `);
    },
    // TMDB's details move out of each profile's shows and recommendations
    // into one `titles` row. Nothing says when a copy was fetched,
    // so the one that knows the latest episode is kept, with the episodes of
    // seasons only other copies have, and `fetchedAt` is left empty: its age
    // is unknown. A poster on a row without a TMDB id has nowhere to go, and
    // no client sets one.
    50: (db) => {
      db.exec(`
        CREATE TABLE titles (
      mediaType TEXT NOT NULL CHECK (mediaType IN ('tv', 'movie')),
      tmdbId INTEGER NOT NULL,
      title TEXT,
      posterUrl TEXT,
      nextEpisodeReleaseDate TEXT,
      lastAiredDate TEXT,
      totalSeasons INTEGER,
      totalEpisodes INTEGER,
      tmdbData TEXT,
      watchRegion TEXT,
      fetchedAt INTEGER,
      PRIMARY KEY (mediaType, tmdbId)
        );
        CREATE INDEX idx_shows_title ON shows (mediaType, tmdbId);
        CREATE INDEX idx_recommendations_title ON recommendations (mediaType, tmdbId);
      `);
      const columns = [
        "posterUrl",
        "nextEpisodeReleaseDate",
        "lastAiredDate",
        "totalSeasons",
        "totalEpisodes",
      ] as const;
      type Copy = Record<(typeof columns)[number] | "tmdbData", string | number | null>;
      const titles = db
        .prepare(
          `SELECT mediaType, tmdbId FROM shows WHERE tmdbId IS NOT NULL
           UNION SELECT mediaType, tmdbId FROM recommendations WHERE tmdbId IS NOT NULL`,
        )
        .all() as Array<{ mediaType: string; tmdbId: number }>;
      const copiesOf = db.prepare(`
        SELECT ${columns.join(", ")}, tmdbData FROM shows
        WHERE mediaType = @mediaType AND tmdbId = @tmdbId
        UNION ALL
        SELECT posterUrl, NULL, NULL, NULL, NULL, tmdbData FROM recommendations
        WHERE mediaType = @mediaType AND tmdbId = @tmdbId
      `);
      const insert = db.prepare(`
        INSERT INTO titles (mediaType, tmdbId, title, ${columns.join(", ")}, tmdbData, watchRegion)
        VALUES (@mediaType, @tmdbId, @title, ${columns.map((c) => `@${c}`).join(", ")}, @tmdbData, @watchRegion)
      `);
      for (const key of titles) {
        const copies = (copiesOf.all(key) as Copy[])
          .map((copy) => {
            const details = parseTitleDetails(copy.tmdbData);
            return { copy, details, fields: details && titleFieldsFromDetails(details) };
          })
          .sort(
            (a, b) =>
              Number(b.details !== null) - Number(a.details !== null) ||
              (b.fields?.lastAiredDate ?? "").localeCompare(a.fields?.lastAiredDate ?? "") ||
              (b.fields?.totalEpisodes ?? 0) - (a.fields?.totalEpisodes ?? 0),
          );
        const fields = copies[0].fields;
        let details = copies[0].details;
        for (const other of copies.slice(1)) {
          if (details) details = withEpisodesFrom(details, other.details);
        }
        const values = Object.fromEntries(
          columns.map((column) => [
            column,
            (column === "posterUrl" ? null : fields?.[column]) ??
              copies
                .map(({ copy }) => copy[column])
                .find((value) => value != null && value !== "") ??
              null,
          ]),
        );
        insert.run({
          ...key,
          ...values,
          title: fields?.title ?? null,
          tmdbData: details && JSON.stringify(details),
          watchRegion: fields?.watchRegion ?? null,
        });
      }
      for (const column of [...columns, "tmdbData"]) {
        db.exec(`ALTER TABLE shows DROP COLUMN ${column}`);
      }
      for (const column of ["posterUrl", "tmdbData"]) {
        db.exec(`ALTER TABLE recommendations DROP COLUMN ${column}`);
      }
      // Details are no longer edits of a row, so their edit times go.
      db.exec(`
        DELETE FROM sync_field_edits WHERE entityType IN ('show', 'recommendation')
          AND field IN (${[...columns, "tmdbData"].map((field) => `'${field}'`).join(", ")})
      `);
      createTitleTriggers(db);
    },

    // Titles sync on their own, so the sync log stops carrying
    // their details. They were most of its size.
    51: (db) => {
      db.exec(`
        UPDATE sync_operations
        SET payload = json_remove(
          payload, '$.posterUrl', '$.nextEpisodeReleaseDate', '$.lastAiredDate',
          '$.totalSeasons', '$.totalEpisodes', '$.tmdbData'
        )
        WHERE entityType IN ('show', 'recommendation') AND json_valid(payload)
      `);
    },

    // A deleted copy of a title names the copy it was combined into
    // (server/services/titleCopies.ts).
    52: (db) => {
      db.exec("ALTER TABLE sync_tombstones ADD COLUMN mergedInto TEXT");
    },

    // What each combined pair of copies held (server/services/titleCopies.ts).
    53: (db) => {
      db.exec(`
        CREATE TABLE combined_copies (
          id INTEGER PRIMARY KEY,
          profileId TEXT NOT NULL,
          entityType TEXT NOT NULL,
          removedId TEXT NOT NULL,
          keptId TEXT NOT NULL,
          combinedAt INTEGER NOT NULL,
          removedCopy TEXT NOT NULL,
          keptCopy TEXT NOT NULL
        )
      `);
    },

    // A profile's device fields say who it belongs to, which the web app can
    // change, not where it was made (server/services/profileOwner.ts). A
    // registration records the device that took the profile local, if one did
    // (server/services/profileTakeLocal.ts).
    54: (db) => {
      db.exec(`
        ALTER TABLE profiles RENAME COLUMN originKind TO ownerKind;
        ALTER TABLE profiles RENAME COLUMN originDeviceId TO ownerDeviceId;
        ALTER TABLE profiles RENAME COLUMN originDeviceName TO ownerDeviceName;
        ALTER TABLE private_profiles RENAME COLUMN originDeviceName TO ownerDeviceName;
        ALTER TABLE private_profiles ADD COLUMN takenLocalBy TEXT;
      `);
    },

    // The devices' private profiles that use the household source list
    // (server/services/privateProfiles.ts).
    55: (db) => {
      db.exec(`
        CREATE TABLE private_household_users (
          privateProfileId TEXT NOT NULL,
          deviceId TEXT NOT NULL,
          PRIMARY KEY (privateProfileId, deviceId)
        )
      `);
    },

    // Whether the household looks for new releases, and what it last found
    // (server/releaseCheck.ts).
    56: (db) => {
      db.exec(`
        ALTER TABLE instance ADD COLUMN releaseCheckEnabled INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE instance ADD COLUMN releaseCheckedAt INTEGER;
        ALTER TABLE instance ADD COLUMN latestRelease TEXT;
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

  // A newer MyTV has upgraded this database, and this one does not know
  // its tables: writing to them could lose what the newer one stored.
  if (version > LATEST_SCHEMA_VERSION) {
    throw new Error(
      `[DB] This database is at schema version ${version}, from a newer MyTV than this one ` +
        `(${LATEST_SCHEMA_VERSION}). Install that version or newer to use it.`,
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
