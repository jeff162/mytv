import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-backup-import-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const dataIORoutes = (await import("../routes/dataIO")).default;
const profilesRoutes = (await import("../routes/profiles")).default;
const showsRoutes = (await import("../routes/shows")).default;

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec("DELETE FROM shows; DELETE FROM profiles; DELETE FROM sources; DELETE FROM recommendations; DELETE FROM network_preferences;");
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

test("a full server backup round-trips through replace", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfileWithShow(baseUrl);
    const shareSecret = () =>
      (db.prepare("SELECT shareSecret FROM profiles WHERE id = ?").get(profileId) as { shareSecret: string }).shareSecret;
    const secretBefore = shareSecret();
    const exportResponse = await fetch(`${baseUrl}/api/export?type=full`, {
      headers: { "x-profile-id": profileId },
    });
    const backup = await exportResponse.json();
    assert.equal(backup.type, "mytv-backup-full");

    const response = await importBackup(baseUrl, profileId, { backup, strategy: "replace" });

    assert.equal(response.status, 200, await response.clone().text());
    const show = db.prepare("SELECT title FROM shows WHERE profileId = ?").get(profileId) as { title: string } | undefined;
    assert.equal(show?.title, "Severance");
    // Friends hold this secret, so a restore must keep it.
    assert.equal(shareSecret(), secretBefore);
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

    const response = await importBackup(baseUrl, profileId, { backup: reordered, strategy: "additive" });

    assert.equal(response.status, 200, await response.clone().text());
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

test("a backup from before schema 20 imports with its text timestamps converted", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfileWithShow(baseUrl);
    // Schema-19 backups wrote timestamps as ISO or SQLite-format text.
    const backup = {
      type: "mytv-backup-all",
      schemaVersion: 19,
      shows: [
        {
          id: "old-show",
          title: "Below Deck",
          tmdbId: 50042,
          status: "watching",
          lastAiredDate: "2026-10-26",
          lastWatchedAt: "2026-10-31T23:48:13.198Z",
          createdAt: "2026-04-30 17:34:15",
          updatedAt: "2026-11-01 00:01:12",
        },
      ],
      sources: [
        { id: "old-source", name: "fubo", type: "streaming", isActive: 0, suspendedAt: "2026-06-01T00:00:00.000Z", updatedAt: "2026-05-02 16:16:14" },
      ],
      recommendations: [{ id: "old-rec", title: "Slow Horses", createdAt: "2026-05-03 02:08:27" }],
      contacts: [],
      networkPrefs: [{ networkName: "Bravo", serviceName: "fubo", updatedAt: "2026-05-02 16:16:14" }],
    };

    const response = await importBackup(baseUrl, profileId, { backup, strategy: "replace" });

    assert.equal(response.status, 200, await response.clone().text());
    const show = db.prepare("SELECT lastWatchedAt, createdAt, updatedAt, lastAiredDate FROM shows WHERE profileId = ? AND tmdbId = 50042").get(profileId);
    assert.deepEqual(show, {
      lastWatchedAt: Date.UTC(2026, 9, 31, 23, 48, 13, 198),
      createdAt: Date.UTC(2026, 3, 30, 17, 34, 15),
      updatedAt: Date.UTC(2026, 10, 1, 0, 1, 12),
      lastAiredDate: "2026-10-26",
    });
    const source = db.prepare("SELECT suspendedAt, updatedAt FROM sources WHERE name = 'fubo'").get();
    assert.deepEqual(source, { suspendedAt: Date.UTC(2026, 5, 1), updatedAt: Date.UTC(2026, 4, 2, 16, 16, 14) });

    // No text timestamp is left anywhere the import wrote.
    const columns = db
      .prepare(
        `SELECT m.name AS tableName, p.name AS columnName
         FROM sqlite_master m, pragma_table_info(m.name) p
         WHERE m.type = 'table' AND p.name LIKE '%At'`,
      )
      .all() as Array<{ tableName: string; columnName: string }>;
    for (const { tableName, columnName } of columns) {
      const text = db
        .prepare(`SELECT COUNT(*) AS n FROM ${tableName} WHERE typeof(${columnName}) = 'text'`)
        .get() as { n: number };
      assert.equal(text.n, 0, `${tableName}.${columnName}`);
    }
  });
});

test("a pre-schema-20 backup with an unreadable timestamp is refused", async () => {
  await withApp(async (baseUrl) => {
    const profileId = await createProfileWithShow(baseUrl);
    const backup = {
      type: "mytv-backup-all",
      schemaVersion: 19,
      shows: [{ id: "bad", title: "Bad", tmdbId: 1, updatedAt: "last tuesday" }],
    };

    const response = await importBackup(baseUrl, profileId, { backup, strategy: "replace" });

    assert.equal(response.status, 400);
    assert.match((await response.json()).error, /Unrecognized timestamp/);
    const shows = db.prepare("SELECT title FROM shows WHERE profileId = ?").all(profileId);
    assert.deepEqual(shows, [{ title: "Severance" }]);
  });
});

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
  if (!address || typeof address === "string") throw new Error("Expected in-process server address");

  try {
    await run(`http://127.0.0.1:${address.port}`);
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
}
