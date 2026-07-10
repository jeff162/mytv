/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import Database from "better-sqlite3";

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
 * BACKUP-COMPATIBILITY NOTE FOR FUTURE MIGRATIONS: backups carry a
 * `schemaVersion` field as of this writing. When you add a new
 * migration, consider whether a backup made under the previous
 * schema can be restored verbatim under the new one. Two common
 * shapes:
 *
 *   - Pure additive (ALTER TABLE ADD COLUMN with a sensible default
 *     or NULL): old backups still import cleanly. No action needed.
 *   - Rename / split / fan-out / semantic shift: an old backup
 *     can't be restored into the new schema without data
 *     transformation. When you ship such a migration, also enable
 *     the scratch-DB restore path described in `docs/TODO.md`
 *     ("Backup migration via scratch database"). Until that path
 *     exists, refuse to import backups whose `schemaVersion` is
 *     older than the migration that introduced the break — better
 *     a clear error than silent data corruption.
 */
export const LATEST_SCHEMA_VERSION = 19;

/**
 * Constructs the current baseline schema in an empty database.
 *
 * The baseline today happens to be v12 — that's an accident of
 * timing, not a permanent contract. As old migrations get retired
 * (once no databases need them, they become dead code) this
 * function evolves forward to the new baseline. The migration
 * ladder layered on top continues from wherever the baseline lands.
 *
 * Used in two places:
 *   - `server/db.ts` on fresh installs to construct the latest
 *     schema directly, then stamp `user_version = LATEST` so
 *     `applyMigrations` is a no-op.
 *   - The planned scratch-DB backup-restore path (`docs/TODO.md`):
 *     seed an empty scratch DB at the baseline, then apply
 *     migrations forward to reach the backup's schema version.
 *
 * Idempotent on a baseline-or-newer database (every CREATE uses
 * IF NOT EXISTS), so it's safe to call as a safety-net bootstrap.
 */
export function buildBaseSchema(db: Database.Database): void {
  db.exec(`
    CREATE TABLE IF NOT EXISTS profiles (
      id TEXT PRIMARY KEY,
      accountId TEXT DEFAULT 'local',
      name TEXT NOT NULL,
      avatar TEXT,
      originKind TEXT NOT NULL DEFAULT 'server',
      originDeviceId TEXT,
      originDeviceName TEXT,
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
      detailsVersion INTEGER NOT NULL DEFAULT 1,
      availabilityVersion INTEGER NOT NULL DEFAULT 1,
      relationshipVersion INTEGER NOT NULL DEFAULT 1,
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
      createdAt DATETIME DEFAULT CURRENT_TIMESTAMP,
      updatedAt DATETIME DEFAULT CURRENT_TIMESTAMP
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
    );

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
    );

    CREATE TABLE IF NOT EXISTS sync_tombstones (
      accountId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      entityType TEXT NOT NULL,
      entityId TEXT NOT NULL,
      deletedAt TEXT NOT NULL,
      operationId TEXT,
      PRIMARY KEY (accountId, profileId, entityType, entityId)
    );

    CREATE INDEX IF NOT EXISTS idx_shows_user_updated ON shows (userId, updatedAt DESC);
    CREATE INDEX IF NOT EXISTS idx_shows_user_status ON shows (userId, status);
    CREATE INDEX IF NOT EXISTS idx_shows_user_archived ON shows (userId, isArchived);
    CREATE INDEX IF NOT EXISTS idx_recommendations_user ON recommendations (userId, createdAt DESC);
    CREATE INDEX IF NOT EXISTS idx_received_recommendations_user ON received_recommendations (userId);
    CREATE INDEX IF NOT EXISTS idx_pending_recommendations_recipient ON pending_recommendations (recipientProfileId);
    CREATE INDEX IF NOT EXISTS idx_contacts_profile ON contacts (profileId);
    CREATE INDEX IF NOT EXISTS idx_sources_user ON sources (userId);
    CREATE INDEX IF NOT EXISTS idx_sync_operations_profile_sequence ON sync_operations (accountId, profileId, sequence);
    CREATE INDEX IF NOT EXISTS idx_sync_operations_device_sequence ON sync_operations (deviceId, sequence);
    CREATE INDEX IF NOT EXISTS idx_sync_devices_profile ON sync_devices (accountId, profileId, lastSeenAt DESC);
    CREATE INDEX IF NOT EXISTS idx_sync_tombstones_profile ON sync_tombstones (accountId, profileId, deletedAt DESC);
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
 * specific version rather than running all the way to LATEST. Used
 * by the planned scratch-DB backup-restore path: build at the
 * backup's schema version, insert verbatim, then run the rest.
 * Defaults to LATEST when omitted (the normal live-DB case).
 *
 * MIGRATION-AUTHORING CONVENTION: each entry in `migrations` below
 * evolves a database from version N-1 to version N. It may assume
 * the v_(N-1) schema is already in place — either from `buildBaseSchema`
 * (on fresh installs and scratch DBs) or from the prior entries in
 * this ladder (on real upgrades). Migrations should NOT try to
 * construct missing tables from scratch; that's `buildBaseSchema`'s
 * job, and conflating the two breaks the assumption that lets us
 * run a partial ladder against a scratch DB during backup restore.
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

      // Step 1: Handle LOCAL mode data where userId is actually a profile ID.
      // If a row in shows/etc has a userId that exists in the profiles table, it's local.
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

      // Step 2: Handle FIREBASE mode data where userId is the Google Auth UID and profileId is now NULL.
      for (const table of tablesToAddProfileId) {
        const rowsMissingProfile = db
          .prepare(`SELECT DISTINCT userId FROM ${table} WHERE profileId IS NULL OR profileId = ''`)
          .all() as any[];

        for (const row of rowsMissingProfile) {
          const googleUid = row.userId;
          // Check if we already created a default profile for this Google UID
          let defaultProfile = db
            .prepare("SELECT id FROM profiles WHERE accountId = ? LIMIT 1")
            .get(googleUid) as any;

          if (!defaultProfile) {
            const newProfileId = Date.now().toString(36) + Math.random().toString(36).substring(2);
            db.prepare(
              "INSERT INTO profiles (id, accountId, name, avatar) VALUES (?, ?, ?, ?)",
            ).run(
              newProfileId,
              googleUid,
              "My Profile",
              "https://api.dicebear.com/7.x/initials/svg?seed=MP&backgroundColor=283593",
            );
            defaultProfile = { id: newProfileId };

            db.prepare(
              `UPDATE ${table} SET profileId = ? WHERE userId = ? AND (profileId IS NULL OR profileId = '')`,
            ).run(defaultProfile.id, googleUid);
          } else {
            db.prepare(
              `UPDATE ${table} SET profileId = ? WHERE userId = ? AND (profileId IS NULL OR profileId = '')`,
            ).run(defaultProfile.id, googleUid);
          }
        }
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
