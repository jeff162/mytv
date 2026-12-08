import assert from "node:assert/strict";
import test from "node:test";

// Zone-less SQLite timestamps must be read as UTC. Run in a non-UTC zone so a
// UTC machine (like CI) can't hide them being read as local time.
process.env.TZ = "America/New_York";

const { default: Database } = await import("better-sqlite3");
const { applyMigrations, buildBaseSchema } = await import("../../database-migrations");

// The schema-19 baseline, as released, so the fixture has the column types
// and CURRENT_TIMESTAMP defaults real upgraded databases have.
const V19_SCHEMA = `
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
  `;

const utc = (...parts: Parameters<typeof Date.UTC>) => Date.UTC(...parts);

function buildVersion19Database() {
  const db = new Database(":memory:");
  db.exec(V19_SCHEMA);
  db.pragma("user_version = 19");
  const insert = (sql: string, ...values: unknown[]) => db.prepare(sql).run(...values);

  insert(
    "INSERT INTO profiles (id, name, createdAt) VALUES ('p1', 'Jamie', '2026-05-02 00:38:04')",
  );
  insert(
    `INSERT INTO shows (id, userId, profileId, title, tmdbData, lastAiredDate, lastWatchedAt, createdAt, updatedAt)
     VALUES ('s1', 'local', 'p1', 'Below Deck', ?, '2026-10-26', '2026-10-31T23:48:13.198Z', '2026-04-30 17:34:15', '2026-10-31T23:50:34.357662Z')`,
    JSON.stringify({ first_air_date: "2013-07-01" }),
  );
  // A NULL in a column that becomes required, and a NULL optional timestamp.
  insert(
    "INSERT INTO shows (id, userId, profileId, title, lastWatchedAt, createdAt, updatedAt) VALUES ('s2', 'local', 'p1', 'Never Watched', NULL, NULL, '2026-11-01 00:01:12')",
  );
  insert(
    "INSERT INTO sources (id, userId, profileId, name, type, suspendedAt, updatedAt) VALUES ('src1', 'local', 'p1', 'fubo', 'streaming', '2026-06-01T00:00:00.000Z', '2026-05-02 16:16:14')",
  );
  insert(
    "INSERT INTO sources (id, userId, profileId, name, type, suspendedAt, updatedAt) VALUES ('src2', 'local', 'p1', 'Netflix', 'streaming', NULL, '2026-05-02 16:16:14')",
  );
  insert(
    "INSERT INTO recommendations (id, userId, profileId, title, createdAt, updatedAt) VALUES ('r1', 'local', 'p1', 'Slow Horses', '2026-05-03 02:08:27', '2026-05-02T16:15:54.000Z')",
  );
  insert(
    "INSERT INTO contacts (id, userId, profileId, name, updatedAt) VALUES ('c1', 'local', 'p1', 'Sid', '2026-05-02 14:29:21')",
  );
  insert("INSERT INTO show_recommenders (showId, contactId) VALUES ('s1', 'c1')");
  insert(
    "INSERT INTO recommendation_recommenders (recommendationId, contactId) VALUES ('r1', 'c1')",
  );
  insert(
    "INSERT INTO network_preferences (userId, profileId, networkName, serviceName, updatedAt) VALUES ('local', 'p1', 'Bravo', 'fubo', '2026-05-02 16:16:14')",
  );
  insert(
    "INSERT INTO received_recommendations (id, userId, profileId, contactId, receivedAt) VALUES ('rr1', 'local', 'p1', 'c1', '2026-07-01 12:00:00')",
  );
  insert(
    "INSERT INTO sent_recommendations (recommendationId, contactId, sentAt) VALUES ('r1', 'c1', '2026-07-02 12:00:00')",
  );
  insert(
    "INSERT INTO pending_recommendations (id, senderProfileId, recipientProfileId, recommendationIds, sentAt) VALUES ('pr1', 'p1', 'p2', '[]', '2026-11-01 00:59:28')",
  );
  insert(
    "INSERT INTO account_settings (accountId, key, value, updatedAt) VALUES ('local', 'householdSources', 'true', '2026-05-02 16:16:14')",
  );
  insert(
    "INSERT INTO instance (singleton, instanceId, createdAt) VALUES (1, 'instance-1', '2026-05-14 21:52:34')",
  );
  insert(
    `INSERT INTO sync_operations (operationId, accountId, profileId, deviceId, entityType, entityId, action, payload, createdAt, receivedAt, appliedAt)
     VALUES ('op1', 'local', 'p1', 'phone', 'show', 's1', 'update', ?, '2026-10-31T23:50:34.357662Z', '2026-10-31 23:50:36', '2026-10-31T23:50:36.522Z')`,
    JSON.stringify({
      id: "s1",
      lastWatchedAt: "2026-10-31T23:48:13.198Z",
      createdAt: "2026-04-30 17:34:15",
      updatedAt: "2026-10-31T23:50:34.357662Z",
      lastAiredDate: "2026-10-26",
      tmdbData: { last_episode_to_air: { air_date: "2026-10-26" } },
    }),
  );
  insert(
    "INSERT INTO sync_operations (operationId, accountId, profileId, deviceId, entityType, entityId, action, payload, createdAt, receivedAt, appliedAt) VALUES ('op2', 'local', 'p1', 'phone', 'show', 's2', 'delete', NULL, '2026-11-01T01:25:41.073Z', '2026-11-01 01:25:42', NULL)",
  );
  insert(
    "INSERT INTO sync_devices (deviceId, accountId, profileId, createdAt, updatedAt, lastSeenAt) VALUES ('phone', 'local', 'p1', '2026-06-21 17:28:47', '2026-10-22 13:00:38', '2026-11-01 11:15:49')",
  );
  insert(
    "INSERT INTO sync_tombstones (accountId, profileId, entityType, entityId, deletedAt) VALUES ('local', 'p1', 'show', 's9', '2026-10-01T00:00:00.000Z')",
  );
  return db;
}

function rowCounts(db: InstanceType<typeof Database>) {
  const tables = db
    .prepare(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
    )
    .all() as Array<{ name: string }>;
  return Object.fromEntries(
    tables.map(({ name }) => [
      name,
      (db.prepare(`SELECT COUNT(*) AS n FROM ${name}`).get() as { n: number }).n,
    ]),
  );
}

function schemaShape(db: InstanceType<typeof Database>) {
  const tables = db
    .prepare(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
    )
    .all() as Array<{ name: string }>;
  const indexes = db
    .prepare(
      "SELECT name, tbl_name FROM sqlite_master WHERE type = 'index' AND sql IS NOT NULL ORDER BY name",
    )
    .all();
  const triggers = db
    .prepare("SELECT name, tbl_name FROM sqlite_master WHERE type = 'trigger' ORDER BY name")
    .all();
  return {
    tables: Object.fromEntries(
      tables.map(({ name }) => [
        name,
        (db.prepare(`PRAGMA table_info(${name})`).all() as Array<Record<string, unknown>>)
          .map(({ name: column, type, notnull, dflt_value, pk }) => ({
            column,
            type,
            notnull,
            dflt_value,
            pk,
          }))
          .sort((a, b) => String(a.column).localeCompare(String(b.column))),
      ]),
    ),
    indexes,
    triggers,
  };
}

test("migration 20 converts every timestamp to epoch milliseconds", () => {
  const db = buildVersion19Database();
  const countsBefore = rowCounts(db);
  const startedAt = Date.now();
  applyMigrations(db, 20);
  const finishedAt = Date.now();

  assert.equal(db.pragma("user_version", { simple: true }), 20);
  assert.deepEqual(rowCounts(db), countsBefore);

  const one = (sql: string) => db.prepare(sql).get() as Record<string, unknown>;
  assert.deepEqual(one("SELECT createdAt FROM profiles"), { createdAt: utc(2026, 4, 2, 0, 38, 4) });
  assert.deepEqual(
    one("SELECT lastWatchedAt, createdAt, updatedAt, lastAiredDate FROM shows WHERE id = 's1'"),
    {
      lastWatchedAt: utc(2026, 9, 31, 23, 48, 13, 198),
      createdAt: utc(2026, 3, 30, 17, 34, 15),
      updatedAt: utc(2026, 9, 31, 23, 50, 34, 357),
      lastAiredDate: "2026-10-26",
    },
  );
  const unwatched = one("SELECT lastWatchedAt, createdAt, updatedAt FROM shows WHERE id = 's2'");
  assert.equal(unwatched.lastWatchedAt, null);
  assert.ok(
    (unwatched.createdAt as number) >= startedAt && (unwatched.createdAt as number) <= finishedAt,
  );
  assert.equal(unwatched.updatedAt, utc(2026, 10, 1, 0, 1, 12));
  assert.deepEqual(db.prepare("SELECT suspendedAt, updatedAt FROM sources ORDER BY id").all(), [
    { suspendedAt: utc(2026, 5, 1), updatedAt: utc(2026, 4, 2, 16, 16, 14) },
    { suspendedAt: null, updatedAt: utc(2026, 4, 2, 16, 16, 14) },
  ]);
  assert.deepEqual(one("SELECT createdAt, updatedAt FROM recommendations"), {
    createdAt: utc(2026, 4, 3, 2, 8, 27),
    updatedAt: utc(2026, 4, 2, 16, 15, 54),
  });
  assert.deepEqual(one("SELECT updatedAt FROM contacts"), {
    updatedAt: utc(2026, 4, 2, 14, 29, 21),
  });
  assert.deepEqual(one("SELECT updatedAt FROM network_preferences"), {
    updatedAt: utc(2026, 4, 2, 16, 16, 14),
  });
  assert.deepEqual(one("SELECT receivedAt FROM received_recommendations"), {
    receivedAt: utc(2026, 6, 1, 12),
  });
  assert.deepEqual(one("SELECT sentAt FROM sent_recommendations"), { sentAt: utc(2026, 6, 2, 12) });
  assert.deepEqual(one("SELECT sentAt FROM pending_recommendations"), {
    sentAt: utc(2026, 10, 1, 0, 59, 28),
  });
  assert.deepEqual(one("SELECT updatedAt FROM account_settings"), {
    updatedAt: utc(2026, 4, 2, 16, 16, 14),
  });
  assert.deepEqual(one("SELECT createdAt FROM instance"), {
    createdAt: utc(2026, 4, 14, 21, 52, 34),
  });
  assert.deepEqual(one("SELECT createdAt, updatedAt, lastSeenAt FROM sync_devices"), {
    createdAt: utc(2026, 5, 21, 17, 28, 47),
    updatedAt: utc(2026, 9, 22, 13, 0, 38),
    lastSeenAt: utc(2026, 10, 1, 11, 15, 49),
  });
  assert.deepEqual(one("SELECT deletedAt FROM sync_tombstones"), { deletedAt: utc(2026, 9, 1) });

  const operations = db
    .prepare(
      "SELECT payload, createdAt, receivedAt, appliedAt FROM sync_operations ORDER BY sequence",
    )
    .all() as Array<{
    payload: string | null;
    createdAt: number;
    receivedAt: number;
    appliedAt: number | null;
  }>;
  assert.equal(operations[0].createdAt, utc(2026, 9, 31, 23, 50, 34, 357));
  assert.equal(operations[0].receivedAt, utc(2026, 9, 31, 23, 50, 36));
  assert.equal(operations[0].appliedAt, utc(2026, 9, 31, 23, 50, 36, 522));
  assert.deepEqual(JSON.parse(operations[0].payload!), {
    id: "s1",
    lastWatchedAt: utc(2026, 9, 31, 23, 48, 13, 198),
    createdAt: utc(2026, 3, 30, 17, 34, 15),
    updatedAt: utc(2026, 9, 31, 23, 50, 34, 357),
    // Calendar dates, top-level or nested in TMDB data, are not timestamps.
    lastAiredDate: "2026-10-26",
    tmdbData: { last_episode_to_air: { air_date: "2026-10-26" } },
  });
  assert.equal(operations[1].payload, null);
  assert.equal(operations[1].appliedAt, null);
});

test("an upgraded database has the same schema as a fresh install", () => {
  // Migration 20 carries its own frozen table definitions. This catches them
  // drifting from buildBaseSchema, which would leave upgraded and fresh
  // databases with different columns or defaults.
  const upgraded = buildVersion19Database();
  applyMigrations(upgraded);
  const fresh = new Database(":memory:");
  buildBaseSchema(fresh);
  assert.deepEqual(schemaShape(upgraded), schemaShape(fresh));
});

test("every timestamp column is an integer with no text default", () => {
  // Derived from the schema so a timestamp column added later is checked
  // without anyone remembering to list it here.
  const fresh = new Database(":memory:");
  buildBaseSchema(fresh);
  const columns = fresh
    .prepare(
      `SELECT m.name AS tableName, p.name AS columnName, p.type, p.dflt_value AS defaultValue
       FROM sqlite_master m, pragma_table_info(m.name) p
       WHERE m.type = 'table' AND p.name LIKE '%At'`,
    )
    .all() as Array<{
    tableName: string;
    columnName: string;
    type: string;
    defaultValue: string | null;
  }>;
  assert.ok(columns.length > 0);
  for (const column of columns) {
    const label = `${column.tableName}.${column.columnName}`;
    assert.equal(column.type, "INTEGER", label);
    assert.ok(!/CURRENT_TIMESTAMP|datetime|strftime/i.test(column.defaultValue ?? ""), label);
  }

  // A row inserted without timestamps gets numeric defaults.
  fresh.prepare("INSERT INTO profiles (id, name) VALUES ('p', 'Default')").run();
  const row = fresh.prepare("SELECT typeof(createdAt) AS type FROM profiles").get() as {
    type: string;
  };
  assert.equal(row.type, "integer");
});

test("migration 20 stops and rolls back on an unreadable timestamp", () => {
  const db = buildVersion19Database();
  db.prepare("UPDATE contacts SET updatedAt = 'last tuesday'").run();
  assert.throws(() => applyMigrations(db), /Unrecognized timestamp/);
  assert.equal(db.pragma("user_version", { simple: true }), 19);
  const contact = db.prepare("SELECT updatedAt FROM contacts").get() as { updatedAt: string };
  assert.equal(contact.updatedAt, "last tuesday");
});
