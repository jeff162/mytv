import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-backup-import-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { RECOMMENDATION_SELECT, SHOW_SELECT } = await import("../titles");
const { insertRecommendation, insertShow } = await import("../rowInserts");
const dataIORoutes = (await import("../routes/dataIO")).default;
const profilesRoutes = (await import("../routes/profiles")).default;
const showsRoutes = (await import("../routes/shows")).default;
const { computeIntegrityHash } = await import("../routes/dataIO");
const { BACKUP_FORMAT_VERSION } = await import("../backupFormat");

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec(
    "DELETE FROM shows; DELETE FROM profiles; DELETE FROM sources; DELETE FROM recommendations;",
  );
});

test("an exported backup imports when sent as the web app sends it", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfileWithShow(baseUrl);
    const backup = await exportBackup(baseUrl, profileId);

    const response = await importBackup(baseUrl, profileId, {
      backup,
      strategy: "additive",
      recommenderName: "Imported Data",
    });

    assert.equal(response.status, 200, await response.clone().text());
    assert.equal((await response.json()).success, true);
  });
});

test("a backup modified after export is refused", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfileWithShow(baseUrl);
    const backup = await exportBackup(baseUrl, profileId);
    backup.shows[0].title = "Edited By Hand";

    const response = await importBackup(baseUrl, profileId, { backup, strategy: "additive" });

    assert.equal(response.status, 400);
    assert.match((await response.json()).error, /integrity check failed/i);
  });
});

test("the integrity hash does not depend on field order", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfileWithShow(baseUrl);
    const backup = await exportBackup(baseUrl, profileId);
    const reordered = reverseKeys(backup);
    assert.notEqual(JSON.stringify(reordered), JSON.stringify(backup));

    const response = await importBackup(baseUrl, profileId, {
      backup: reordered,
      strategy: "additive",
    });

    assert.equal(response.status, 200, await response.clone().text());
  });
});

test("a backup without an integrity hash is refused", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfileWithShow(baseUrl);
    const backup = await exportBackup(baseUrl, profileId);
    delete backup.integrityHash;
    backup.shows[0].title = "Edited By Hand";

    const response = await importBackup(baseUrl, profileId, { backup, strategy: "replace" });

    assert.equal(response.status, 400);
    assert.match((await response.json()).error, /missing its integrity hash/);
    assertLibraryUnchanged(profileId);
  });
});

test("a request without the backup wrapper is refused", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfileWithShow(baseUrl);
    const backup = await exportBackup(baseUrl, profileId);

    const response = await importBackup(baseUrl, profileId, { ...backup, strategy: "additive" });

    assert.equal(response.status, 400);
    assert.match((await response.json()).error, /backup/i);
  });
});

test("a backup without a format version is refused as too old", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfileWithShow(baseUrl);
    // Backups from before format versioning carried only schemaVersion.
    const backup = {
      type: "mytv-backup-all",
      schemaVersion: 21,
      shows: [{ id: "old-show", title: "Below Deck", tmdbId: 50042, status: "watching" }],
    };

    const response = await importBackup(baseUrl, profileId, { backup, strategy: "replace" });

    assert.equal(response.status, 400);
    assert.match((await response.json()).error, /older version of MyTV/);
    assertLibraryUnchanged(profileId);
  });
});

test("a backup from a newer format is refused", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfileWithShow(baseUrl);
    const backup = await exportBackup(baseUrl, profileId);
    backup.backupFormat = BACKUP_FORMAT_VERSION + 1;
    backup.shows[0].title = "From The Future";

    const response = await importBackup(baseUrl, profileId, { backup, strategy: "replace" });

    assert.equal(response.status, 400);
    assert.match((await response.json()).error, /newer version of MyTV/);
    assertLibraryUnchanged(profileId);
  });
});

// Formats before 11 came from test installs before MyTV went public.
test("a backup from before the oldest restorable format is refused", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfileWithShow(baseUrl);
    const backup = await exportBackup(baseUrl, profileId);
    backup.backupFormat = 10;
    backup.shows[0].title = "From The Past";

    const response = await importBackup(baseUrl, profileId, { backup, strategy: "replace" });

    assert.equal(response.status, 400);
    assert.match((await response.json()).error, /older version of MyTV/);
    assertLibraryUnchanged(profileId);
  });
});

test("a backup whose format version is not a number is refused", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfileWithShow(baseUrl);
    const backup = await exportBackup(baseUrl, profileId);
    backup.backupFormat = "1";

    const response = await importBackup(baseUrl, profileId, { backup, strategy: "replace" });

    assert.equal(response.status, 400);
    assert.match((await response.json()).error, /format isn't recognized/);
    assertLibraryUnchanged(profileId);
  });
});

test("a backup's movies restore as movies, and an unreadable media type is refused", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfileWithShow(baseUrl);
    const exported = await exportBackup(baseUrl, profileId);
    const { integrityHash: _, ...payload } = exported;
    void _;
    const withShow = (show: Record<string, unknown>) => {
      const backup = { ...payload, shows: [...payload.shows, show] };
      return { ...backup, integrityHash: computeIntegrityHash(backup) };
    };
    const heat = { ...payload.shows[0], id: "heat", title: "Heat", mediaType: "movie" };

    const refused = await importBackup(baseUrl, profileId, {
      backup: withShow({ ...heat, mediaType: "person" }),
      strategy: "replace",
    });
    assert.equal(refused.status, 400);
    assertLibraryUnchanged(profileId);

    const restored = await importBackup(baseUrl, profileId, {
      backup: withShow(heat),
      strategy: "replace",
    });
    assert.equal(restored.status, 200, await restored.clone().text());
    assert.deepEqual(
      db
        .prepare("SELECT title, mediaType FROM shows WHERE profileId = ? ORDER BY title")
        .all(profileId),
      [
        { title: "Heat", mediaType: "movie" },
        { title: "Severance", mediaType: "tv" },
      ],
    );
  });
});

function assertLibraryUnchanged(profileId: string) {
  const shows = db.prepare("SELECT title FROM shows WHERE profileId = ?").all(profileId);
  assert.deepEqual(shows, [{ title: "Severance" }]);
}

async function createProfile(baseUrl: string, name: string): Promise<string> {
  const response = await fetch(`${baseUrl}/api/profiles`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ name }),
  });
  assert.equal(response.status, 200);
  return (await response.json()).id;
}

async function createProfileWithShow(baseUrl: string): Promise<string> {
  const profileResponse = await fetch(`${baseUrl}/api/profiles`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ name: "Backup Tester" }),
  });
  assert.equal(profileResponse.status, 200);
  const profile = await profileResponse.json();

  const showResponse = await fetch(`${baseUrl}/api/shows`, {
    method: "POST",
    headers: { "content-type": "application/json", "x-profile-id": profile.id },
    body: JSON.stringify({ title: "Severance", service: "Apple TV", status: "watching" }),
  });
  assert.equal(showResponse.status, 200);
  return profile.id;
}

async function exportBackup(baseUrl: string, profileId: string) {
  const response = await fetch(`${baseUrl}/api/export?type=all`, {
    headers: { "x-profile-id": profileId },
  });
  assert.equal(response.status, 200);
  const backup = await response.json();
  assert.equal(typeof backup.integrityHash, "string");
  assert.equal(backup.backupFormat, BACKUP_FORMAT_VERSION);
  assert.equal(backup.shows.length, 1);
  return backup;
}

function importBackup(baseUrl: string, profileId: string, body: unknown) {
  return fetch(`${baseUrl}/api/import`, {
    method: "POST",
    headers: { "content-type": "application/json", "x-profile-id": profileId },
    body: JSON.stringify(body),
  });
}

function reverseKeys(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(reverseKeys);
  if (value && typeof value === "object") {
    return Object.fromEntries(
      Object.keys(value as Record<string, unknown>)
        .reverse()
        .map((key) => [key, reverseKeys((value as Record<string, unknown>)[key])]),
    );
  }
  return value;
}

async function withApp(run: (baseUrl: string) => Promise<void>) {
  const app = express();
  app.use(express.json({ limit: "50mb" }));
  [profilesRoutes, showsRoutes, dataIORoutes].forEach((route) => app.use(route));

  const server = await new Promise<import("node:http").Server>((resolve) => {
    const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
  });
  const address = server.address();
  if (!address || typeof address === "string")
    throw new Error("Expected in-process server address");

  try {
    await run(`http://127.0.0.1:${address.port}`);
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
}

// A device builds its backups itself (clients/flutter/lib/src/backup/
// backup_export.dart). The shared fixture holds the file it must produce;
// these tests hold the server to accepting it, and the fixture to the
// server's current tables.
const deviceBackup = JSON.parse(
  fs.readFileSync(new URL("../../test/fixtures/backup-export.json", import.meta.url), "utf8"),
) as { expected: { profile: Record<string, any>; showsOnly: Record<string, any> } };

test("a device backup imports into a profile", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Device Restore");
    const backup = deviceBackup.expected.profile;

    const response = await importBackup(baseUrl, profileId, { backup, strategy: "additive" });

    assert.equal(response.status, 200, await response.clone().text());
    const shows = db
      .prepare(`${SHOW_SELECT} WHERE shows.profileId = ? ORDER BY shows.title`)
      .all(profileId) as Array<{
      title: string;
      tmdbData: string | null;
      isArchived: number;
      rating: number | null;
    }>;
    assert.deepEqual(
      shows.map((show) => show.title),
      backup.shows.map((show: { title: string }) => show.title).sort(),
    );
    const severance = shows.find((show) => show.title === "Severance");
    assert.equal(JSON.parse(severance!.tmdbData!).name, "Severance");
    assert.equal(shows.find((show) => show.title !== "Severance")!.isArchived, 1);
    const recommendation = db
      .prepare(`${RECOMMENDATION_SELECT} WHERE recommendations.profileId = ?`)
      .get(profileId) as { title: string; tmdbData: string | null };
    assert.equal(recommendation.title, "The Bear");
    assert.equal(JSON.parse(recommendation.tmdbData!).name, "The Bear");
    const contact = db.prepare("SELECT name FROM contacts WHERE profileId = ?").get(profileId) as {
      name: string;
    };
    assert.deepEqual(contact, { name: "Sid" });
  });
});

test("a device shows-only backup imports", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Device Shows");

    const response = await importBackup(baseUrl, profileId, {
      backup: deviceBackup.expected.showsOnly,
      strategy: "additive",
    });

    assert.equal(response.status, 200, await response.clone().text());
    const count = db
      .prepare("SELECT COUNT(*) AS n FROM shows WHERE profileId = ?")
      .get(profileId) as { n: number };
    assert.equal(count.n, 2);
  });
});

test("a device backup has the server's current format and columns", () => {
  const backup = deviceBackup.expected.profile;
  assert.equal(backup.backupFormat, BACKUP_FORMAT_VERSION);
  // The server exports whole rows, so a column added to one of these tables
  // must reach the device export too.
  const columns = (table: string) =>
    (db.prepare(`PRAGMA table_info(${table})`).all() as Array<{ name: string }>)
      .map((c) => c.name)
      .sort();
  const selected = (select: string) =>
    db
      .prepare(select)
      .columns()
      .map((c) => c.name)
      .sort();
  const keys = (row: Record<string, unknown>) => Object.keys(row).sort();
  assert.deepEqual(keys(backup.shows[0]), selected(SHOW_SELECT));
  assert.deepEqual(keys(backup.sources[0]), columns("sources"));
  assert.deepEqual(keys(backup.recommendations[0]), selected(RECOMMENDATION_SELECT));
  assert.deepEqual(keys(backup.contacts[0]), columns("contacts"));
  assert.deepEqual(keys(backup.recommenders[0]), columns("recommenders"));
  assert.deepEqual(keys(backup.episodeMarks[0]), columns("episode_marks"));
  assert.deepEqual(keys(backup.profile), columns("profiles"));
});

// Backup sources linked "Same as" (alias) and "Provided by" a Netflix
// source. The ids are the backup server's; the target has none of them.
function linkedSources(profileId: string) {
  const row = (id: string, name: string, links: Record<string, string> = {}) => ({
    id,
    profileId,
    name,
    type: id === "src-netflix" ? "service" : "network",
    isActive: 1,
    networkName: null,
    aliasForSourceId: null,
    providedBySourceId: null,
    suspendedAt: null,
    detailsVersion: 1,
    availabilityVersion: 1,
    relationshipVersion: 1,
    updatedAt: 1000,
    ...links,
  });
  return [
    row("src-netflix", "Netflix"),
    row("src-nflx", "NFLX", { aliasForSourceId: "src-netflix" }),
    row("src-originals", "Netflix Originals", { providedBySourceId: "src-netflix" }),
    row("src-orphan", "Orphan", { providedBySourceId: "src-gone" }),
  ];
}

function profileBackup(profileId: string) {
  const payload = {
    type: "mytv-backup-all",
    backupFormat: BACKUP_FORMAT_VERSION,
    exportedAt: 1000,
    profileId,
    shows: [],
    sources: linkedSources("backup-profile"),
    recommendations: [],
    contacts: [],
  };
  return { ...payload, integrityHash: computeIntegrityHash(payload) };
}

function sourceLinks(profileId: string) {
  const rows = db
    .prepare(
      "SELECT id, name, aliasForSourceId, providedBySourceId FROM sources WHERE profileId = ?",
    )
    .all(profileId) as Array<{
    id: string;
    name: string;
    aliasForSourceId: string | null;
    providedBySourceId: string | null;
  }>;
  const byName = new Map(rows.map((row) => [row.name, row]));
  return { byName, idOf: (name: string) => byName.get(name)?.id };
}

test("a profile import keeps source links pointing at the restored sources", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Links Replace");

    const response = await importBackup(baseUrl, profileId, {
      backup: profileBackup(profileId),
      strategy: "replace",
    });

    assert.equal(response.status, 200, await response.clone().text());
    const { byName, idOf } = sourceLinks(profileId);
    assert.notEqual(idOf("Netflix"), "src-netflix");
    assert.equal(byName.get("NFLX")!.aliasForSourceId, idOf("Netflix"));
    assert.equal(byName.get("Netflix Originals")!.providedBySourceId, idOf("Netflix"));
    assert.equal(byName.get("Orphan")!.providedBySourceId, null);
  });
});

test("a profile merge links restored sources to a same-named source already here", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Links Merge");
    db.prepare(
      "INSERT INTO sources (id, profileId, name, type, isActive) VALUES ('target-netflix', ?, 'Netflix', 'service', 1)",
    ).run(profileId);

    const response = await importBackup(baseUrl, profileId, {
      backup: profileBackup(profileId),
      strategy: "additive",
    });

    assert.equal(response.status, 200, await response.clone().text());
    const { byName } = sourceLinks(profileId);
    assert.equal(byName.size, 4);
    assert.equal(byName.get("NFLX")!.aliasForSourceId, "target-netflix");
    assert.equal(byName.get("Netflix Originals")!.providedBySourceId, "target-netflix");
  });
});

test("a full-backup merge links restored sources to a same-named source already here", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Links Full Merge");
    db.prepare(
      "INSERT INTO sources (id, profileId, name, type, isActive) VALUES ('target-netflix', ?, 'Netflix', 'service', 1)",
    ).run(profileId);
    const payload = {
      type: "mytv-backup-full",
      backupFormat: BACKUP_FORMAT_VERSION,
      exportedAt: 1000,
      profiles: [],
      sources: linkedSources(profileId),
    };
    const backup = { ...payload, integrityHash: computeIntegrityHash(payload) };

    const response = await importBackup(baseUrl, profileId, { backup, strategy: "additive" });

    assert.equal(response.status, 200, await response.clone().text());
    const { byName } = sourceLinks(profileId);
    assert.equal(byName.get("Netflix")!.id, "target-netflix");
    assert.equal(byName.get("NFLX")!.id, "src-nflx");
    assert.equal(byName.get("NFLX")!.aliasForSourceId, "target-netflix");
    assert.equal(byName.get("Netflix Originals")!.providedBySourceId, "target-netflix");
    assert.equal(byName.get("Orphan")!.providedBySourceId, null);
  });
});

test("a full backup with a profile whose id is the household scope's is refused", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Household Id");
    const payload = {
      type: "mytv-backup-full",
      backupFormat: BACKUP_FORMAT_VERSION,
      exportedAt: 1000,
      profiles: [{ id: "__household__", name: "Edited" }],
    };
    const backup = { ...payload, integrityHash: computeIntegrityHash(payload) };

    for (const strategy of ["additive", "replace"]) {
      const response = await importBackup(baseUrl, profileId, { backup, strategy });
      assert.equal(response.status, 400, await response.clone().text());
    }
    assert.equal(db.prepare("SELECT 1 FROM profiles WHERE id = '__household__'").get(), undefined);
    assert.ok(db.prepare("SELECT 1 FROM profiles WHERE id = ?").get(profileId));
  });
});

test("a full-backup merge matches shows with no TMDB id and replaces no other show", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Hand-Entered Full Merge");
    const insertShow = db.prepare(
      `INSERT INTO shows (id, profileId, title, mediaType, tmdbId, comments, createdAt, updatedAt)
       VALUES (?, ?, ?, ?, ?, ?, 500, ?)`,
    );
    insertShow.run("same-id", profileId, "Home Movies", "tv", null, "edited here", 3000);
    insertShow.run("here-only", profileId, "Garden Diary", "tv", null, "here", 1000);
    insertShow.run("taken-id", profileId, "Severance", "movie", 95396, "here", 1000);
    const backupShow = (show: Record<string, unknown>) => ({
      profileId,
      mediaType: "tv",
      tmdbId: null,
      createdAt: 500,
      ...show,
    });
    const payload = {
      type: "mytv-backup-full",
      backupFormat: BACKUP_FORMAT_VERSION,
      exportedAt: 4000,
      profiles: [],
      shows: [
        // The same row, from before it was edited here.
        backupShow({ id: "same-id", title: "Home Movies", comments: "older", updatedAt: 2000 }),
        // The same show under another id, edited since in the backup.
        backupShow({ id: "other-id", title: " garden diary ", comments: "newer", updatedAt: 2000 }),
        // Another show whose id is that of a different show here.
        backupShow({ id: "taken-id", title: "Pottery Notes", comments: "backup", updatedAt: 2000 }),
      ],
    };
    const backup = { ...payload, integrityHash: computeIntegrityHash(payload) };

    const response = await importBackup(baseUrl, profileId, { backup, strategy: "additive" });

    assert.equal(response.status, 200, await response.clone().text());
    const rows = db
      .prepare("SELECT id, title, tmdbId, comments FROM shows WHERE profileId = ? ORDER BY title")
      .all(profileId) as Array<{
      id: string;
      title: string;
      tmdbId: number | null;
      comments: string;
    }>;
    assert.deepEqual(
      rows.map(({ title, comments }) => ({ title, comments })),
      [
        { title: "Garden Diary", comments: "newer" },
        { title: "Home Movies", comments: "edited here" },
        { title: "Pottery Notes", comments: "backup" },
        { title: "Severance", comments: "here" },
      ],
    );
    assert.equal(rows.find((row) => row.title === "Garden Diary")!.id, "here-only");
    assert.equal(rows.find((row) => row.title === "Severance")!.id, "taken-id");
    assert.notEqual(rows.find((row) => row.title === "Pottery Notes")!.id, "taken-id");
  });
});

test("a full-backup merge matches recommendations and friends and replaces no other row", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Recs And Friends Full Merge");
    const otherProfileId = await createProfile(baseUrl, "Other Profile");
    const insertRec = db.prepare(
      `INSERT INTO recommendations (id, profileId, title, mediaType, tmdbId, notes, createdAt)
       VALUES (?, ?, ?, ?, ?, ?, 500)`,
    );
    insertRec.run("rec-hand", profileId, "Garden Diary", "tv", null, "here");
    insertRec.run("rec-tmdb", profileId, "Severance", "movie", 95396, "here");
    const insertFriend = db.prepare(
      "INSERT INTO contacts (id, profileId, name, friendProfileId) VALUES (?, ?, ?, NULL)",
    );
    insertFriend.run("friend-renamed", profileId, "Robin B.");
    insertFriend.run("friend-elsewhere", otherProfileId, "Jordan");
    const backupRec = (rec: Record<string, unknown>) => ({
      profileId,
      mediaType: "tv",
      tmdbId: null,
      createdAt: 500,
      ...rec,
    });
    const payload = {
      type: "mytv-backup-full",
      backupFormat: BACKUP_FORMAT_VERSION,
      exportedAt: 4000,
      profiles: [],
      recommendations: [
        // The same recommendation under another id.
        backupRec({ id: "rec-other", title: " garden diary ", notes: "backup" }),
        // Another recommendation whose id is that of a different one here.
        backupRec({ id: "rec-tmdb", title: "Pottery Notes", notes: "backup" }),
      ],
      contacts: [
        // The same friend, from before it was renamed here.
        { id: "friend-renamed", profileId, name: "Robin", friendProfileId: null },
        // Another friend whose id is a friend's on another profile.
        { id: "friend-elsewhere", profileId, name: "Alex", friendProfileId: null },
      ],
    };
    const backup = { ...payload, integrityHash: computeIntegrityHash(payload) };

    const response = await importBackup(baseUrl, profileId, { backup, strategy: "additive" });

    assert.equal(response.status, 200, await response.clone().text());
    const recs = db
      .prepare("SELECT id, title, notes FROM recommendations WHERE profileId = ? ORDER BY title")
      .all(profileId) as Array<{ id: string; title: string; notes: string }>;
    assert.deepEqual(
      recs.map(({ title, notes }) => ({ title, notes })),
      [
        { title: "Garden Diary", notes: "here" },
        { title: "Pottery Notes", notes: "backup" },
        { title: "Severance", notes: "here" },
      ],
    );
    assert.equal(recs.find((rec) => rec.title === "Severance")!.id, "rec-tmdb");
    const friends = db
      .prepare("SELECT id, profileId, name FROM contacts WHERE profileId IN (?, ?) ORDER BY name")
      .all(profileId, otherProfileId) as Array<{ id: string; profileId: string; name: string }>;
    assert.deepEqual(
      friends.map(({ profileId: owner, name }) => ({ owner, name })),
      [
        { owner: profileId, name: "Alex" },
        { owner: otherProfileId, name: "Jordan" },
        { owner: profileId, name: "Robin B." },
      ],
    );
    assert.equal(friends.find((friend) => friend.name === "Jordan")!.id, "friend-elsewhere");
  });
});

// The merge rules, shared with Flutter's device restore
// (clients/flutter/test/backup_import_test.dart).
const mergeFixture = JSON.parse(
  fs.readFileSync(new URL("../../test/fixtures/backup-merge.json", import.meta.url), "utf8"),
) as {
  target: Record<
    "shows" | "sources" | "recommendations" | "contacts" | "recommenders" | "episodeMarks",
    Array<Record<string, unknown>>
  >;
  backup: Record<string, unknown>;
  expected: Record<
    "shows" | "sources" | "recommendations" | "contacts" | "recommenders",
    Array<Record<string, unknown>>
  >;
  expectedReplace: Record<
    "shows" | "sources" | "recommendations" | "contacts" | "recommenders",
    Array<Record<string, unknown>>
  >;
};

function insertRow(table: string, row: Record<string, unknown>) {
  const columns = Object.keys(row);
  db.prepare(
    `INSERT INTO ${table} (${columns.join(", ")}) VALUES (${columns.map(() => "?").join(", ")})`,
  ).run(...columns.map((column) => row[column] as never));
}

// Shows and recommendations, whose title details go to a table of their own.
function insertTitledRows(
  profileId: string,
  rows: Record<"shows" | "recommendations", Array<Record<string, unknown>>>,
) {
  for (const show of rows.shows) insertShow({ mediaType: "tv", ...show, profileId } as any);
  for (const rec of rows.recommendations)
    insertRecommendation({ mediaType: "tv", ...rec, profileId } as any);
}

// By code unit, as the Flutter test sorts, so the fixture has one order for
// names that are not ASCII.
const byLowerCase = (key: string) => (a: Record<string, unknown>, b: Record<string, unknown>) => {
  const [x, y] = [String(a[key]).toLowerCase(), String(b[key]).toLowerCase()];
  return x < y ? -1 : x > y ? 1 : 0;
};

// A series and a film may share a title, so media type breaks the tie.
const byTitle = (a: Record<string, unknown>, b: Record<string, unknown>) =>
  byLowerCase("title")(a, b) || String(a.mediaType).localeCompare(String(b.mediaType));

// Runs the shared fixture: its target data in a fresh profile, then its
// backup imported with [strategy]. Returns the rows in the fixture's
// expected shape.
async function importMergeFixture(baseUrl: string, strategy: "additive" | "replace") {
  const profileId = await createProfile(baseUrl, `Merge Fixture ${strategy}`);
  db.prepare("DELETE FROM contacts").run();
  insertTitledRows(profileId, mergeFixture.target);
  for (const table of ["sources", "contacts", "recommenders", "episodeMarks"] as const) {
    for (const row of mergeFixture.target[table])
      insertRow(table === "episodeMarks" ? "episode_marks" : table, { ...row, profileId });
  }

  const response = await importBackup(baseUrl, profileId, {
    backup: mergeFixture.backup,
    strategy,
  });
  assert.equal(response.status, 200, await response.clone().text());

  const shows = db
    .prepare(
      "SELECT title, mediaType, tmdbId, currentSeason, currentEpisode, status, isArchived, rating, comments, updatedAt FROM shows WHERE profileId = ?",
    )
    .all(profileId) as Array<Record<string, unknown>>;
  const sources = db
    .prepare(
      "SELECT id, name, type, isActive, suspendedAt, aliasForSourceId, providedBySourceId FROM sources WHERE profileId = ?",
    )
    .all(profileId) as Array<Record<string, any>>;
  const nameOf = (id: string | null) =>
    id ? (sources.find((s) => s.id === id)?.name ?? `missing ${id}`) : null;
  const recommendations = db
    .prepare("SELECT title, mediaType, tmdbId, notes FROM recommendations WHERE profileId = ?")
    .all(profileId) as Array<Record<string, unknown>>;
  const contacts = db
    .prepare("SELECT name, friendProfileId FROM contacts WHERE profileId = ?")
    .all(profileId) as Array<Record<string, unknown>>;
  return {
    shows: shows.sort(byTitle),
    sources: sources
      .map((s) => ({
        name: s.name,
        type: s.type,
        isActive: s.isActive,
        suspendedAt: s.suspendedAt,
        sameAs: nameOf(s.aliasForSourceId),
        providedBy: nameOf(s.providedBySourceId),
      }))
      .sort(byLowerCase("name")),
    recommendations: recommendations.sort(byTitle),
    contacts: contacts.sort(byLowerCase("name")),
    recommenders: fixtureRecommenders(profileId),
    episodeMarks: db
      .prepare(
        `SELECT s.title AS show, m.seasonNumber, m.episodeNumber, m.state FROM episode_marks m
         JOIN shows s ON s.id = m.showId WHERE m.profileId = ? ORDER BY 1, 2, 3`,
      )
      .all(profileId),
  };
}

// A profile's recommender rows as the shared fixtures give them: parent
// title, friend name and name, sorted by parent title then name.
function fixtureRecommenders(profileId: string) {
  return (
    db
      .prepare(
        `SELECT r.parentKind, COALESCE(s.title, rec.title) AS parent, c.name AS friend, r.name
         FROM recommenders r
         LEFT JOIN shows s ON r.parentKind = 'show' AND s.id = r.parentId
         LEFT JOIN recommendations rec ON r.parentKind = 'recommendation' AND rec.id = r.parentId
         LEFT JOIN contacts c ON c.id = r.contactId
         WHERE r.profileId = ?`,
      )
      .all(profileId) as Array<Record<string, unknown>>
  ).sort((a, b) => byLowerCase("parent")(a, b) || byLowerCase("name")(a, b));
}

test("a profile merge follows the shared merge fixture", async () => {
  await withApp(async (baseUrl) => {
    assert.deepEqual(await importMergeFixture(baseUrl, "additive"), mergeFixture.expected);
  });
});

test("a profile Replace follows the shared merge fixture", async () => {
  await withApp(async (baseUrl) => {
    assert.deepEqual(await importMergeFixture(baseUrl, "replace"), mergeFixture.expectedReplace);
  });
});

// Import as Recommendations, shared with Flutter's device import
// (clients/flutter/test/backup_import_test.dart).
const recommendationsFixture = JSON.parse(
  fs.readFileSync(
    new URL("../../test/fixtures/backup-recommendations.json", import.meta.url),
    "utf8",
  ),
) as {
  recommenderName: string;
  target: Record<
    "shows" | "recommendations" | "contacts" | "recommenders",
    Array<Record<string, unknown>>
  >;
  backup: Record<string, unknown>;
  expected: Record<"recommendations" | "recommenders", Array<Record<string, unknown>>>;
};

test("a merge keeps the profile's name and picture; a Replace restores the backup's", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfileWithShow(baseUrl);
    const identity = () =>
      db.prepare("SELECT name, initials, color FROM profiles WHERE id = ?").get(profileId);
    db.prepare("UPDATE profiles SET name = 'Before', initials = 'BE' WHERE id = ?").run(profileId);
    const before = identity();
    const backup = await exportBackup(baseUrl, profileId);
    db.prepare("UPDATE profiles SET name = 'After', initials = 'AF' WHERE id = ?").run(profileId);
    const after = identity();

    const merged = await importBackup(baseUrl, profileId, { backup, strategy: "additive" });
    assert.equal(merged.status, 200, await merged.clone().text());
    assert.deepEqual(identity(), after);

    const replaced = await importBackup(baseUrl, profileId, { backup, strategy: "replace" });
    assert.equal(replaced.status, 200, await replaced.clone().text());
    assert.deepEqual(identity(), before);
  });
});

test("importing as recommendations follows the shared fixture", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Recommendations Fixture");
    insertTitledRows(profileId, recommendationsFixture.target);
    for (const table of ["contacts", "recommenders"] as const) {
      for (const row of recommendationsFixture.target[table])
        insertRow(table, { ...row, profileId });
    }

    const response = await importBackup(baseUrl, profileId, {
      backup: recommendationsFixture.backup,
      strategy: "recommendations",
      recommenderName: recommendationsFixture.recommenderName,
    });

    assert.equal(response.status, 200, await response.clone().text());
    const recommendations = db
      .prepare(
        `SELECT title, tmdbId, notes, service, posterUrl FROM (${RECOMMENDATION_SELECT}) WHERE profileId = ?`,
      )
      .all(profileId) as Array<Record<string, unknown>>;
    assert.deepEqual(
      recommendations.sort(byLowerCase("title")),
      recommendationsFixture.expected.recommendations,
    );
    assert.deepEqual(
      fixtureRecommenders(profileId).map(({ parentKind: _, ...row }) => row),
      recommendationsFixture.expected.recommenders,
    );
    const shows = db.prepare("SELECT title FROM shows WHERE profileId = ?").all(profileId);
    assert.deepEqual(shows, [{ title: "Severance" }]);
  });
});

test("a profile import keeps this server's install id", async () => {
  await withApp(async (baseUrl) => {
    const { getInstanceId } = await import("../instance");
    const before = getInstanceId();
    const profileId = await createProfile(baseUrl, "Other Install");
    const { integrityHash: _, ...payload } = profileBackup(profileId);
    const foreign = { ...payload, instanceId: "another-install" };
    const backup = { ...foreign, integrityHash: computeIntegrityHash(foreign) };

    for (const strategy of ["replace", "additive", "recommendations"]) {
      const response = await importBackup(baseUrl, profileId, { backup, strategy });
      assert.equal(response.status, 200, await response.clone().text());
    }

    assert.equal(getInstanceId(), before);
  });
});

test("a full Replace from another system makes this server a new system", async () => {
  await withApp(async (baseUrl) => {
    const { getInstanceId } = await import("../instance");
    const profileId = await createProfileWithShow(baseUrl);
    const exportResponse = await fetch(`${baseUrl}/api/export?type=full`, {
      headers: { "x-profile-id": profileId },
    });
    const { integrityHash: _, ...exported } = await exportResponse.json();
    const fromElsewhere = { ...exported, instanceId: "another-install" };
    const elsewhere = { ...fromElsewhere, integrityHash: computeIntegrityHash(fromElsewhere) };
    const fromHere = { ...exported, integrityHash: computeIntegrityHash(exported) };
    const importFull = async (backup: unknown, strategy: string) => {
      const response = await importBackup(baseUrl, profileId, { backup, strategy });
      assert.equal(response.status, 200, await response.clone().text());
      return (await response.json()).instanceChanged;
    };

    const original = getInstanceId();
    assert.equal(await importFull(fromHere, "replace"), false);
    assert.equal(getInstanceId(), original);
    assert.equal(await importFull(elsewhere, "additive"), false);
    assert.equal(getInstanceId(), original);

    assert.equal(await importFull(elsewhere, "replace"), true);
    const renewed = getInstanceId();
    assert.notEqual(renewed, original);
    assert.notEqual(renewed, "another-install");
  });
});

test("a full Replace brings the Caddy root its devices trust; a Merge keeps this server's", async () => {
  await withApp(async (baseUrl) => {
    const { rememberCaddyRoot, rememberedCaddyRoot } = await import("../caddyRootChange");
    const oldMachine =
      "9C:04:6C:1D:F0:0B:52:74:51:63:51:B6:67:75:28:02:31:06:D5:3F:2D:89:26:6A:01:75:B3:CE:6B:0B:88:60";
    const freshInstall =
      "2E:4D:56:AA:CF:38:C1:1B:95:62:E5:DC:57:FB:E3:93:B3:6D:66:49:87:D1:7B:C6:7C:52:40:E2:EF:E6:43:18";
    const profileId = await createProfileWithShow(baseUrl);
    rememberCaddyRoot(oldMachine);
    const exportResponse = await fetch(`${baseUrl}/api/export?type=full`, {
      headers: { "x-profile-id": profileId },
    });
    const { integrityHash: _, ...exported } = await exportResponse.json();
    assert.equal(exported.caddyRootSha256, oldMachine);
    const signed = (payload: object) => ({
      ...payload,
      integrityHash: computeIntegrityHash(payload),
    });
    const restore = async (backup: unknown, strategy: string) => {
      const response = await importBackup(baseUrl, profileId, { backup, strategy });
      assert.equal(response.status, 200, await response.clone().text());
    };

    // The backup restored on a fresh install, whose Caddy made its own authority.
    rememberCaddyRoot(freshInstall);
    await restore(signed(exported), "additive");
    assert.equal(rememberedCaddyRoot(), freshInstall);
    await restore(signed({ ...exported, caddyRootSha256: null }), "replace");
    assert.equal(rememberedCaddyRoot(), freshInstall);
    await restore(signed(exported), "replace");
    assert.equal(rememberedCaddyRoot(), oldMachine);
  });
});

function showsBackup(
  profileId: string,
  shows: Array<Record<string, unknown>>,
  sources: unknown[] = [],
  contacts: unknown[] = [],
) {
  const payload = {
    type: "mytv-backup-all",
    backupFormat: BACKUP_FORMAT_VERSION,
    exportedAt: 1000,
    profileId,
    shows,
    sources,
    recommendations: [],
    contacts,
  };
  return { ...payload, integrityHash: computeIntegrityHash(payload) };
}

test("a merge that moves a show's position raises its progress version", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Merge Progress");
    db.prepare(
      `INSERT INTO shows (id, profileId, title, mediaType, tmdbId, currentSeason, currentEpisode,
         progressVersion, status, createdAt, updatedAt)
       VALUES ('show-here', ?, 'Severance', 'tv', 95396, 1, 3, 5, 'watching', 1000, 1000)`,
    ).run(profileId);
    const backupShow = { title: "Severance", mediaType: "tv", tmdbId: 95396, status: "watching" };
    const merge = async (show: Record<string, unknown>) => {
      const response = await importBackup(baseUrl, profileId, {
        backup: showsBackup(profileId, [{ ...backupShow, ...show }]),
        strategy: "additive",
      });
      assert.equal(response.status, 200, await response.clone().text());
      return db
        .prepare(
          "SELECT currentSeason, currentEpisode, progressVersion FROM shows WHERE id = 'show-here'",
        )
        .get();
    };

    // A progress edit queued offline at version 5 is now judged as stale.
    assert.deepEqual(await merge({ currentSeason: 2, currentEpisode: 1, updatedAt: 2000 }), {
      currentSeason: 2,
      currentEpisode: 1,
      progressVersion: 6,
    });
    // Nothing moved, so an edit made from version 6 still stands.
    assert.deepEqual(
      await merge({ currentSeason: 2, currentEpisode: 1, comments: "Rewatch", updatedAt: 3000 }),
      { currentSeason: 2, currentEpisode: 1, progressVersion: 6 },
    );
  });
});

test("a merge matches a source whose name is not ASCII to the one here", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Merge Accents");
    db.prepare(
      "INSERT INTO sources (id, profileId, name, type, isActive) VALUES ('target-tele', ?, 'TÉLÉ-QUÉBEC', 'ota', 1)",
    ).run(profileId);
    const [source] = linkedSources(profileId);

    const response = await importBackup(baseUrl, profileId, {
      backup: showsBackup(profileId, [], [{ ...source, id: "src-tele", name: "Télé-Québec" }]),
      strategy: "additive",
    });

    assert.equal(response.status, 200, await response.clone().text());
    assert.deepEqual(db.prepare("SELECT id FROM sources WHERE profileId = ?").all(profileId), [
      { id: "target-tele" },
    ]);
  });
});

test("a profile merge matches a friend renamed here since the backup", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Merge Renamed Friend");
    db.prepare(
      "INSERT INTO contacts (id, profileId, name, friendProfileId) VALUES ('profile-friend-renamed', ?, 'Robin B.', NULL)",
    ).run(profileId);
    const backup = showsBackup(
      profileId,
      [],
      [],
      [
        // The same friend, from before it was renamed here.
        { id: "profile-friend-renamed", profileId, name: "Robin", friendProfileId: null },
        { id: "profile-friend-new", profileId, name: "Alex", friendProfileId: null },
      ],
    );

    const response = await importBackup(baseUrl, profileId, { backup, strategy: "additive" });

    assert.equal(response.status, 200, await response.clone().text());
    assert.deepEqual(
      db.prepare("SELECT name FROM contacts WHERE profileId = ? ORDER BY name").all(profileId),
      [{ name: "Alex" }, { name: "Robin B." }],
    );
  });
});

test("a restored friend linked to its own profile is kept by name alone", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Restore Self Friend");
    const friend = { profileId, name: "Me", friendProfileId: profileId };
    const profileResponse = await importBackup(baseUrl, profileId, {
      backup: showsBackup(profileId, [], [], [{ id: "self-profile-restore", ...friend }]),
      strategy: "additive",
    });
    assert.equal(profileResponse.status, 200, await profileResponse.clone().text());

    const payload = {
      type: "mytv-backup-full",
      backupFormat: BACKUP_FORMAT_VERSION,
      exportedAt: 1000,
      profiles: [],
      contacts: [{ id: "self-full-restore", ...friend, name: "Myself" }],
    };
    const fullResponse = await importBackup(baseUrl, profileId, {
      backup: { ...payload, integrityHash: computeIntegrityHash(payload) },
      strategy: "additive",
    });
    assert.equal(fullResponse.status, 200, await fullResponse.clone().text());

    assert.deepEqual(
      db
        .prepare("SELECT name, friendProfileId FROM contacts WHERE profileId = ? ORDER BY name")
        .all(profileId),
      [
        { name: "Me", friendProfileId: null },
        { name: "Myself", friendProfileId: null },
      ],
    );
  });
});

test("a restored source with an unknown type is restored as streaming", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Restore Source Type");
    const source = { isActive: 1, updatedAt: 1000 };
    const profileResponse = await importBackup(baseUrl, profileId, {
      backup: showsBackup(
        profileId,
        [],
        [{ ...source, id: "src-p", name: "Cable", type: "cable" }],
      ),
      strategy: "additive",
    });
    assert.equal(profileResponse.status, 200, await profileResponse.clone().text());

    const payload = {
      type: "mytv-backup-full",
      backupFormat: BACKUP_FORMAT_VERSION,
      exportedAt: 1000,
      profiles: [],
      sources: [{ ...source, id: "src-untyped-full", profileId, name: "Satellite" }],
    };
    const fullResponse = await importBackup(baseUrl, profileId, {
      backup: { ...payload, integrityHash: computeIntegrityHash(payload) },
      strategy: "additive",
    });
    assert.equal(fullResponse.status, 200, await fullResponse.clone().text());

    assert.deepEqual(
      db.prepare("SELECT name, type FROM sources WHERE profileId = ? ORDER BY name").all(profileId),
      [
        { name: "Cable", type: "streaming" },
        { name: "Satellite", type: "streaming" },
      ],
    );
  });
});

test("a restored show or recommendation without its creation time is dated by its last change", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Restore Created");
    const payload = {
      type: "mytv-backup-all",
      backupFormat: BACKUP_FORMAT_VERSION,
      exportedAt: 1000,
      profileId,
      shows: [{ id: "undated-show", title: "Undated Show", mediaType: "tv", updatedAt: 5000 }],
      sources: [],
      recommendations: [
        {
          id: "undated-rec",
          title: "Undated Rec",
          mediaType: "tv",
          tmdbId: 9001,
          tmdbData: '{"name":"Undated Rec"}',
          updatedAt: 6000,
        },
      ],
      contacts: [],
    };

    const response = await importBackup(baseUrl, profileId, {
      backup: { ...payload, integrityHash: computeIntegrityHash(payload) },
      strategy: "additive",
    });

    assert.equal(response.status, 200, await response.clone().text());
    assert.deepEqual(
      db.prepare("SELECT createdAt, updatedAt FROM shows WHERE profileId = ?").get(profileId),
      { createdAt: 5000, updatedAt: 5000 },
    );
    assert.deepEqual(
      db
        .prepare(
          `SELECT createdAt, updatedAt, tmdbData FROM (${RECOMMENDATION_SELECT}) WHERE profileId = ?`,
        )
        .get(profileId),
      { createdAt: 6000, updatedAt: 6000, tmdbData: '{"name":"Undated Rec"}' },
    );
  });
});

// Flutter lists recommendations by last change and the web by creation, so
// one restored with its last change as "now" would be out of order on a
// phone.
test("a restored recommendation without its last change is dated by its creation", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Restore Changed");
    const payload = {
      type: "mytv-backup-all",
      backupFormat: BACKUP_FORMAT_VERSION,
      exportedAt: 1000,
      profileId,
      shows: [],
      sources: [],
      recommendations: [
        { id: "unchanged-rec", title: "Unchanged Rec", mediaType: "tv", createdAt: 4000 },
      ],
      contacts: [],
    };

    const response = await importBackup(baseUrl, profileId, {
      backup: { ...payload, integrityHash: computeIntegrityHash(payload) },
      strategy: "additive",
    });

    assert.equal(response.status, 200, await response.clone().text());
    assert.deepEqual(
      db
        .prepare("SELECT createdAt, updatedAt FROM recommendations WHERE profileId = ?")
        .get(profileId),
      { createdAt: 4000, updatedAt: 4000 },
    );
  });
});

test("a full Replace keeps a recommendation's details and last change", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Full Rec Details");
    const payload = {
      type: "mytv-backup-full",
      backupFormat: BACKUP_FORMAT_VERSION,
      exportedAt: 1000,
      profiles: [{ id: profileId, name: "Full Rec Details" }],
      recommendations: [
        {
          id: "full-rec",
          profileId,
          title: "Detailed Rec",
          mediaType: "tv",
          tmdbId: 9002,
          tmdbData: '{"name":"Detailed Rec"}',
          createdAt: 2000,
          updatedAt: 3000,
        },
      ],
    };

    const response = await importBackup(baseUrl, profileId, {
      backup: { ...payload, integrityHash: computeIntegrityHash(payload) },
      strategy: "replace",
    });

    assert.equal(response.status, 200, await response.clone().text());
    assert.deepEqual(
      db
        .prepare(
          `SELECT createdAt, updatedAt, tmdbData FROM (${RECOMMENDATION_SELECT}) WHERE id = 'full-rec'`,
        )
        .get(),
      { createdAt: 2000, updatedAt: 3000, tmdbData: '{"name":"Detailed Rec"}' },
    );
  });
});

test("every restore keeps one source per name in a list", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Source Names");
    const source = { type: "streaming", isActive: 1, updatedAt: 1000 };
    // The second Netflix differs only in case and spaces; NFLX links to it.
    const sources = (prefix: string) => [
      { ...source, id: `${prefix}-netflix`, profileId, name: "Netflix" },
      { ...source, id: `${prefix}-netflix-again`, profileId, name: " netflix " },
      {
        ...source,
        id: `${prefix}-nflx`,
        profileId,
        name: "NFLX",
        aliasForSourceId: `${prefix}-netflix-again`,
      },
    ];
    const names = () =>
      db
        .prepare(
          `SELECT s.name, a.name AS alias FROM sources s
           LEFT JOIN sources a ON a.id = s.aliasForSourceId
           WHERE s.profileId = ? ORDER BY s.name`,
        )
        .all(profileId);
    const expected = [
      { name: "NFLX", alias: "Netflix" },
      { name: "Netflix", alias: null },
    ];
    const restore = async (backup: Record<string, unknown>, strategy: string) => {
      const response = await importBackup(baseUrl, profileId, {
        backup: { ...backup, integrityHash: computeIntegrityHash(backup) },
        strategy,
      });
      assert.equal(response.status, 200, await response.clone().text());
    };
    const fullBackup = (prefix: string) => ({
      type: "mytv-backup-full",
      backupFormat: BACKUP_FORMAT_VERSION,
      exportedAt: 1000,
      profiles: [{ id: profileId, name: "Source Names" }],
      sources: sources(prefix),
    });

    await restore(fullBackup("replace"), "replace");
    assert.deepEqual(names(), expected, "full Replace");

    db.prepare("DELETE FROM sources WHERE profileId = ?").run(profileId);
    await restore(fullBackup("merge"), "additive");
    assert.deepEqual(names(), expected, "full Merge");

    const profileBackup = {
      type: "mytv-backup-all",
      backupFormat: BACKUP_FORMAT_VERSION,
      exportedAt: 1000,
      profileId,
      shows: [],
      sources: sources("profile"),
      recommendations: [],
      contacts: [],
    };
    await restore(profileBackup, "replace");
    assert.deepEqual(names(), expected, "profile Replace");
  });
});

test("a full-backup merge adds a source whose id is taken under a new id", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfile(baseUrl, "Source Id Taken");
    const otherProfileId = await createProfile(baseUrl, "Source Id Owner");
    db.prepare(
      "INSERT INTO sources (id, profileId, name, type, isActive) VALUES ('taken-source', ?, 'Antenna', 'ota', 1)",
    ).run(otherProfileId);
    const payload = {
      type: "mytv-backup-full",
      backupFormat: BACKUP_FORMAT_VERSION,
      exportedAt: 1000,
      profiles: [],
      sources: [
        { id: "taken-source", profileId, name: "Netflix", type: "streaming", isActive: 1 },
        {
          id: "links-to-taken",
          profileId,
          name: "NFLX",
          type: "streaming",
          isActive: 1,
          aliasForSourceId: "taken-source",
        },
      ],
    };

    const response = await importBackup(baseUrl, profileId, {
      backup: { ...payload, integrityHash: computeIntegrityHash(payload) },
      strategy: "additive",
    });

    assert.equal(response.status, 200, await response.clone().text());
    assert.deepEqual(
      db.prepare("SELECT profileId, name FROM sources WHERE id = 'taken-source'").get(),
      { profileId: otherProfileId, name: "Antenna" },
    );
    const netflix = db
      .prepare("SELECT id FROM sources WHERE profileId = ? AND name = 'Netflix'")
      .get(profileId) as { id: string };
    assert.notEqual(netflix.id, "taken-source");
    assert.deepEqual(
      db.prepare("SELECT aliasForSourceId FROM sources WHERE id = 'links-to-taken'").get(),
      { aliasForSourceId: netflix.id },
    );
  });
});

test("a backup holding a show whose status is not a status is refused", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfileWithShow(baseUrl);

    const response = await importBackup(baseUrl, profileId, {
      backup: showsBackup(profileId, [{ title: "Andor", mediaType: "tv", status: "paused" }]),
      strategy: "replace",
    });

    assert.equal(response.status, 400);
    assertLibraryUnchanged(profileId);
  });
});
