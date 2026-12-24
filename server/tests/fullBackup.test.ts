import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-full-backup-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const dataIORoutes = (await import("../routes/dataIO")).default;
const { FULL_BACKUP_TABLES } = await import("../routes/dataIO");
const { FULL_DATASET_PROFILES, seedFullDataset } = await import("./support/fullDataset");

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

// The tables a full backup leaves out, each with why. A new table fails the
// first test until it is in FULL_BACKUP_TABLES or here, so a full backup
// cannot silently lose one.
const NOT_IN_FULL_BACKUP: Record<string, string> = {
  combined_copies: "a record of what this server combined, not the household's data",
  titles: "its details are exported inside the shows and recommendations that use them",
  instance: "this server's identity; a Replace from another system makes a new one",
  server_starts: "this server's own start record",
  sync_devices: "devices register again on their next sync",
  sync_field_edits: "edit times for merging pushed edits; a Replace raises every generation",
  sync_generations: "only go up, so a Replace raises them rather than restore them",
  sync_log_floors: "sync bookkeeping, reset by the raised generations",
  sync_operations: "sync bookkeeping, reset by the raised generations",
  sync_tombstones: "sync bookkeeping, reset by the raised generations",
};

const backupTables: string[] = Object.values(FULL_BACKUP_TABLES);

test("every table is in the full backup or left out with a reason", () => {
  const tables = (
    db
      .prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
      .all() as Array<{ name: string }>
  ).map((t) => t.name);
  assert.deepEqual(
    tables.filter((t) => !backupTables.includes(t) && !(t in NOT_IN_FULL_BACKUP)).sort(),
    [],
    "add each new table to FULL_BACKUP_TABLES in routes/dataIO.ts, or to NOT_IN_FULL_BACKUP here",
  );
  assert.deepEqual(
    [...backupTables, ...Object.keys(NOT_IN_FULL_BACKUP)].filter((t) => !tables.includes(t)),
    [],
  );
});

test("a full backup restores every row of every table through Replace", async () => {
  emptyBackupTables();
  seedFullDataset(db);
  assertEveryColumnSet();
  const before = snapshot();

  await withApp(async (baseUrl) => {
    const profileId = FULL_DATASET_PROFILES.household;
    const exported = await fetch(`${baseUrl}/api/export?type=full`, {
      headers: { "x-profile-id": profileId },
    });
    assert.equal(exported.status, 200);
    const backup = await exported.json();

    // Change every table, so a restore that skipped one would show.
    emptyBackupTables();
    db.exec(`
      INSERT INTO profiles (id, name) VALUES ('${profileId}', 'Changed'), ('other', 'Other');
      INSERT INTO shows (id, profileId, title) VALUES ('stray', '${profileId}', 'Stray');
    `);

    const response = await fetch(`${baseUrl}/api/import`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-profile-id": profileId },
      body: JSON.stringify({ backup, strategy: "replace" }),
    });
    assert.equal(response.status, 200, await response.clone().text());
  });

  assert.deepEqual(snapshot(), before);
});

function emptyBackupTables() {
  for (const table of backupTables) db.prepare(`DELETE FROM ${table}`).run();
}

// Every table's rows, in an order that does not depend on insertion. Titles
// come back from the rows that carried them, without when they were fetched,
// which a backup does not say.
function snapshot(): Record<string, unknown[]> {
  return Object.fromEntries(
    [...backupTables, "titles"].map((table) => [
      table,
      (db.prepare(`SELECT * FROM ${table}`).all() as Record<string, unknown>[])
        .map((row) => JSON.stringify(table === "titles" ? { ...row, fetchedAt: null } : row))
        .sort()
        .map((row) => JSON.parse(row)),
    ]),
  );
}

// A column the dataset leaves empty is one the round trip cannot check.
function assertEveryColumnSet() {
  const empty: string[] = [];
  for (const table of [...backupTables, "titles"]) {
    const columns = db.prepare(`PRAGMA table_info(${table})`).all() as Array<{ name: string }>;
    for (const { name } of columns) {
      const set = db.prepare(`SELECT 1 FROM ${table} WHERE ${name} IS NOT NULL LIMIT 1`).get();
      if (!set) empty.push(`${table}.${name}`);
    }
  }
  assert.deepEqual(empty, [], "set these columns in a row of tests/support/fullDataset.ts");
}

async function withApp(run: (baseUrl: string) => Promise<void>) {
  const app = express();
  app.use(express.json({ limit: "50mb" }));
  app.use(dataIORoutes);
  const server = await new Promise<import("node:http").Server>((resolve) => {
    const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
  });
  try {
    const { port } = server.address() as import("node:net").AddressInfo;
    await run(`http://127.0.0.1:${port}`);
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
}

test("a backup from before profiles had owners reads its device fields as the owner's", async () => {
  const { upgradeBackupFormat } = await import("../backupFormat");
  const result = upgradeBackupFormat({
    backupFormat: 12,
    profile: {
      id: "p",
      originKind: "device",
      originDeviceId: "phone-1",
      originDeviceName: "Pixel",
    },
    profiles: [{ id: "w", originKind: "server", originDeviceId: null, originDeviceName: null }],
    privateProfiles: [{ id: "r", originDeviceName: "iPad" }],
  });
  assert.ok(result.ok);
  assert.deepEqual(result.backup.profile, {
    id: "p",
    ownerKind: "device",
    ownerDeviceId: "phone-1",
    ownerDeviceName: "Pixel",
  });
  assert.deepEqual(result.backup.profiles, [
    { id: "w", ownerKind: "server", ownerDeviceId: null, ownerDeviceName: null },
  ]);
  assert.deepEqual(result.backup.privateProfiles, [{ id: "r", ownerDeviceName: "iPad" }]);
});
