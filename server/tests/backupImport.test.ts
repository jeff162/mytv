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
const { BACKUP_FORMAT_VERSION } = await import("../backupFormat");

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
    assert.equal(backup.backupFormat, BACKUP_FORMAT_VERSION);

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

function assertLibraryUnchanged(profileId: string) {
  const shows = db.prepare("SELECT title FROM shows WHERE profileId = ?").all(profileId);
  assert.deepEqual(shows, [{ title: "Severance" }]);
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
  if (!address || typeof address === "string") throw new Error("Expected in-process server address");

  try {
    await run(`http://127.0.0.1:${address.port}`);
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
}
