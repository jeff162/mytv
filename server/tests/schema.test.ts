import assert from "node:assert/strict";
import Database from "better-sqlite3";
import test from "node:test";

import {
  applyMigrations,
  BASELINE_SCHEMA_VERSION,
  buildBaseSchema,
  LATEST_SCHEMA_VERSION,
} from "../../database-migrations";
import { baselineDatabase } from "./baselineSchema";

test("a database from before the baseline is refused and left as it was", () => {
  const db = new Database(":memory:");
  buildBaseSchema(db);
  db.pragma(`user_version = ${BASELINE_SCHEMA_VERSION - 1}`);
  assert.throws(() => applyMigrations(db), /can't be upgraded/);
  assert.equal(db.pragma("user_version", { simple: true }), BASELINE_SCHEMA_VERSION - 1);
});

test("a database from a newer MyTV is refused and left as it was", () => {
  const db = new Database(":memory:");
  buildBaseSchema(db);
  db.pragma(`user_version = ${LATEST_SCHEMA_VERSION + 1}`);
  assert.throws(() => applyMigrations(db), /from a newer MyTV/);
  assert.equal(db.pragma("user_version", { simple: true }), LATEST_SCHEMA_VERSION + 1);
});

// The tables, columns, keys, indexes and triggers, which a fresh install
// and an upgraded database must agree on.
function schemaShape(db: Database.Database) {
  const objects = db
    .prepare(
      "SELECT type, name, tbl_name AS tableName FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY type, name",
    )
    .all() as Array<{ type: string; name: string; tableName: string }>;
  return objects.map((object) => ({
    ...object,
    columns:
      object.type === "table"
        ? db
            .prepare(
              'SELECT name, type, "notnull", dflt_value, pk FROM pragma_table_info(?) ORDER BY name',
            )
            .all(object.name)
        : object.type === "index"
          ? db
              .prepare("SELECT name, desc FROM pragma_index_xinfo(?) WHERE key = 1")
              .all(object.name)
          : [],
  }));
}

test("a baseline database is brought up to the latest version, the same as a fresh install", () => {
  const db = baselineDatabase();
  applyMigrations(db);
  assert.equal(db.pragma("user_version", { simple: true }), LATEST_SCHEMA_VERSION);

  const fresh = new Database(":memory:");
  buildBaseSchema(fresh);
  assert.deepEqual(schemaShape(db), schemaShape(fresh));
});

test("removing the account keeps every row and takes the account out of the sync log", () => {
  const db = baselineDatabase();
  applyMigrations(db, 48);
  db.exec(`
    INSERT INTO profiles (id, accountId, name) VALUES ('jo', 'local', 'Jo');
    INSERT INTO private_profiles (id, accountId, name) VALUES ('pat', 'local', 'Pat');
    INSERT INTO shows (id, userId, profileId, title) VALUES ('s', 'local', 'jo', 'Severance');
    INSERT INTO sources (id, userId, profileId, name, type) VALUES ('n', 'local', 'jo', 'Netflix', 'streaming');
    INSERT INTO recommendations (id, userId, profileId, title) VALUES ('r', 'local', 'jo', 'Dark');
    INSERT INTO contacts (id, userId, profileId, name) VALUES ('c', 'local', 'jo', 'Robin');
    INSERT INTO recommenders (id, userId, profileId, parentKind, parentId, contactId, name)
      VALUES ('rr', 'local', 'jo', 'show', 's', 'c', 'Robin');
    INSERT INTO episode_marks (id, userId, profileId, showId, seasonNumber, episodeNumber, state, updatedAt)
      VALUES ('s:1:1', 'local', 'jo', 's', 1, 1, 'watched', 1);
    INSERT INTO received_recommendations (id, userId, profileId, contactId) VALUES ('rc', 'local', 'jo', 'c');
    INSERT INTO sent_recommendations (id, userId, profileId, friendProfileId, title)
      VALUES ('sn', 'local', 'jo', 'robin', 'Dark');
    INSERT INTO account_settings (accountId, key, value) VALUES ('local', 'showRecommendations', 'false');
    INSERT INTO sync_operations (operationId, accountId, profileId, deviceId, entityType, entityId, action, payload, createdAt)
      VALUES ('op-1', 'local', 'jo', 'phone', 'show', 's', 'update', '{"id":"s","userId":"local","accountId":"local","title":"Severance"}', 1),
             ('op-2', 'local', 'jo', 'phone', 'show', 's', 'delete', NULL, 2);
    INSERT INTO sync_devices (deviceId, accountId, profileId, name, lastPulledSequence) VALUES ('phone', 'local', 'jo', 'Phone', 2);
    INSERT INTO sync_tombstones (accountId, profileId, entityType, entityId, deletedAt) VALUES ('local', 'jo', 'show', 'old', 5);
    INSERT INTO sync_generations (accountId, scopeId, generation) VALUES ('local', 'jo', 3);
    INSERT INTO sync_log_floors (accountId, profileId, purgedThroughSequence) VALUES ('local', 'jo', 1);
  `);

  applyMigrations(db);

  for (const table of [
    "profiles",
    "private_profiles",
    "shows",
    "sources",
    "recommendations",
    "contacts",
    "recommenders",
    "episode_marks",
    "received_recommendations",
    "sent_recommendations",
    "sync_devices",
    "sync_tombstones",
    "sync_generations",
    "sync_log_floors",
  ]) {
    assert.equal(
      (db.prepare(`SELECT COUNT(*) AS n FROM ${table}`).get() as { n: number }).n,
      1,
      table,
    );
  }
  assert.equal(
    db.prepare("SELECT 1 FROM sqlite_master WHERE name = 'account_settings'").get(),
    undefined,
  );
  assert.deepEqual(
    db.prepare("SELECT operationId, payload FROM sync_operations ORDER BY sequence").all(),
    [
      { operationId: "op-1", payload: '{"id":"s","title":"Severance"}' },
      { operationId: "op-2", payload: null },
    ],
  );
  assert.deepEqual(db.prepare("SELECT * FROM sync_generations").get(), {
    scopeId: "jo",
    generation: 3,
    updatedAt: (db.prepare("SELECT updatedAt FROM sync_generations").get() as { updatedAt: number })
      .updatedAt,
  });
  assert.deepEqual(
    db.prepare("SELECT deviceId, profileId, name, lastPulledSequence FROM sync_devices").get(),
    { deviceId: "phone", profileId: "jo", name: "Phone", lastPulledSequence: 2 },
  );
});

test("profiles' copies of a title's details become one row, merged", () => {
  const db = baselineDatabase();
  applyMigrations(db, 49);
  const episodes = (count: number) =>
    Array.from({ length: count }, (_, i) => ({ episode_number: i + 1, air_date: "2025-01-01" }));
  const older = {
    id: 1,
    name: "Old Name",
    number_of_episodes: 10,
    last_episode_to_air: { air_date: "2025-01-01" },
    seasons: [
      { season_number: 1, episode_count: 5, episodes: episodes(5) },
      { season_number: 2, episode_count: 5, episodes: episodes(4) },
    ],
  };
  const newer = {
    id: 1,
    name: "New Name",
    watch_region: "US",
    number_of_seasons: 2,
    number_of_episodes: 11,
    last_episode_to_air: { air_date: "2025-02-01" },
    seasons: [
      { season_number: 1, episode_count: 5 },
      { season_number: 2, episode_count: 6, episodes: episodes(6) },
    ],
  };
  const addShow = db.prepare(
    `INSERT INTO shows (id, profileId, title, mediaType, tmdbId, posterUrl, nextEpisodeReleaseDate, totalSeasons, tmdbData, rating)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 4)`,
  );
  addShow.run("jo", "jo", "Old Name", "tv", 1, "/jo.jpg", "2025-03-01", 2, JSON.stringify(older));
  addShow.run("pat", "pat", "New Name", "tv", 1, null, null, 2, JSON.stringify(newer));
  addShow.run("film", "pat", "Film", "movie", 1, "/film.jpg", null, null, null);
  addShow.run("typed", "pat", "Typed In", "tv", null, null, null, null, null);
  const addRec = db.prepare(
    "INSERT INTO recommendations (id, profileId, title, tmdbId, posterUrl, tmdbData) VALUES (?, 'pat', ?, ?, ?, ?)",
  );
  addRec.run("r1", "New Name", 1, "/rec.jpg", JSON.stringify({ id: 1, name: "New Name" }));
  addRec.run(
    "r2",
    "Dark",
    2,
    "/dark.jpg",
    JSON.stringify({ id: 2, name: "Dark", number_of_seasons: 3 }),
  );
  db.exec(`
    INSERT INTO sync_field_edits (profileId, entityType, entityId, field, editedAt)
    VALUES ('jo', 'show', 'jo', 'tmdbData', 1), ('jo', 'show', 'jo', 'rating', 1)
  `);

  applyMigrations(db);

  const empty = {
    title: null,
    posterUrl: null,
    nextEpisodeReleaseDate: null,
    lastAiredDate: null,
    totalSeasons: null,
    totalEpisodes: null,
    tmdbData: null,
    watchRegion: null,
    fetchedAt: null,
  };
  const titles = db.prepare("SELECT * FROM titles ORDER BY mediaType, tmdbId").all() as Array<
    Record<string, unknown>
  >;
  assert.deepEqual(
    titles.map((title) => ({
      ...title,
      tmdbData: JSON.parse((title.tmdbData as string) ?? "null"),
    })),
    [
      { ...empty, mediaType: "movie", tmdbId: 1, posterUrl: "/film.jpg" },
      {
        ...empty,
        mediaType: "tv",
        tmdbId: 1,
        title: "New Name",
        posterUrl: "/jo.jpg",
        nextEpisodeReleaseDate: "2025-03-01",
        lastAiredDate: "2025-02-01",
        totalSeasons: 2,
        totalEpisodes: 11,
        watchRegion: "US",
        // The newer copy, with the first season's dates from the other.
        tmdbData: {
          ...newer,
          seasons: [
            { season_number: 1, episode_count: 5, episodes: episodes(5) },
            newer.seasons[1],
          ],
        },
      },
      {
        ...empty,
        mediaType: "tv",
        tmdbId: 2,
        title: "Dark",
        posterUrl: "/dark.jpg",
        totalSeasons: 3,
        tmdbData: { id: 2, name: "Dark", number_of_seasons: 3 },
      },
    ],
  );
  assert.deepEqual(db.prepare("SELECT id, title, rating FROM shows ORDER BY id").all(), [
    { id: "film", title: "Film", rating: 4 },
    { id: "jo", title: "Old Name", rating: 4 },
    { id: "pat", title: "New Name", rating: 4 },
    { id: "typed", title: "Typed In", rating: 4 },
  ]);
  assert.deepEqual(db.prepare("SELECT field FROM sync_field_edits").all(), [{ field: "rating" }]);
});

test("the sync log drops the title details its shows and recommendations carried", () => {
  const db = baselineDatabase();
  applyMigrations(db, 50);
  const insert = db.prepare(
    `INSERT INTO sync_operations (operationId, profileId, deviceId, entityType, entityId, action, payload, createdAt)
     VALUES (@id, 'p', 'd', @entityType, @id, 'update', @payload, 1)`,
  );
  const details = {
    posterUrl: "/p.jpg",
    nextEpisodeReleaseDate: "2025-01-01",
    lastAiredDate: "2024-12-25",
    totalSeasons: 2,
    totalEpisodes: 9,
    tmdbData: { id: 1 },
  };
  const row = { title: "Dark", tmdbId: 1, rating: null };
  for (const entityType of ["show", "recommendation", "incoming_show"]) {
    insert.run({
      id: entityType,
      entityType,
      payload: JSON.stringify({ ...row, ...details }),
    });
  }
  insert.run({ id: "deleted", entityType: "show", payload: null });

  applyMigrations(db);
  const payloads = Object.fromEntries(
    (
      db.prepare("SELECT operationId, payload FROM sync_operations").all() as Array<{
        operationId: string;
        payload: string | null;
      }>
    ).map(({ operationId, payload }) => [operationId, JSON.parse(payload ?? "null")]),
  );
  assert.deepEqual(payloads, {
    show: row,
    recommendation: row,
    incoming_show: { ...row, ...details },
    deleted: null,
  });
});

test("a profile's device fields become its owner's, and registrations keep theirs", () => {
  const db = baselineDatabase();
  applyMigrations(db, 53);
  db.exec(`
    INSERT INTO profiles (id, name, originKind, originDeviceId, originDeviceName)
      VALUES ('p', 'Pat', 'device', 'phone-1', 'Pixel'), ('w', 'Web', 'server', NULL, NULL);
    INSERT INTO private_profiles (id, name, originDeviceName) VALUES ('r', 'Robin', 'iPad');
  `);

  applyMigrations(db);
  assert.deepEqual(
    db
      .prepare("SELECT id, ownerKind, ownerDeviceId, ownerDeviceName FROM profiles ORDER BY id")
      .all(),
    [
      { id: "p", ownerKind: "device", ownerDeviceId: "phone-1", ownerDeviceName: "Pixel" },
      { id: "w", ownerKind: "server", ownerDeviceId: null, ownerDeviceName: null },
    ],
  );
  assert.deepEqual(db.prepare("SELECT ownerDeviceName, takenLocalBy FROM private_profiles").get(), {
    ownerDeviceName: "iPad",
    takenLocalBy: null,
  });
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
