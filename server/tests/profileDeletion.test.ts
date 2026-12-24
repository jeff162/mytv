import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-profile-deletion-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const profilesRoutes = (await import("../routes/profiles")).default;

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

// Columns that say which profile a row belongs to.
const OWNER_COLUMNS = ["profileId", "senderProfileId", "recipientProfileId"];

// Tables with no owner column, each with how a profile's rows are found.
// A new table fails the test until it is added here or has an owner
// column, so deleting a profile cannot silently miss it.
const TABLES_WITHOUT_OWNER: Record<string, "linked" | "not per profile" | "kept"> = {
  profiles: "linked",
  // A private profile is not on the server; its registration has its own
  // removal (services/privateProfiles.ts).
  private_profiles: "not per profile",
  private_household_users: "not per profile",
  // Shared by every profile, and removed with the last row that uses it
  // (titles.test.ts).
  titles: "not per profile",
  instance: "not per profile",
  server_starts: "not per profile",
  // Generations only go up, so a deleted profile's is kept.
  sync_generations: "kept",
};

interface ColumnInfo {
  name: string;
  type: string;
  notnull: number;
  dflt_value: string | null;
}

// Inserts a row owned by `profileId`, filling every other required column.
function insertOwnedRow(table: string, columns: ColumnInfo[], profileId: string, n: number) {
  const values = columns.map((column) => {
    if (OWNER_COLUMNS.includes(column.name)) return profileId;
    if (column.name === "sequence") return null;
    if (column.name === "mediaType") return "tv";
    if (table === "episode_marks" && column.name === "state") return "skipped";
    if (/INT|BOOL/i.test(column.type)) return n;
    return `${table}-${column.name}-${profileId}-${n}`;
  });
  db.prepare(
    `INSERT INTO ${table} (${columns.map((c) => c.name).join(", ")}) VALUES (${columns.map(() => "?").join(", ")})`,
  ).run(...values);
}

test("deleting a profile removes every row keyed by it and nothing else", async () => {
  const tables = (
    db
      .prepare(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
      )
      .all() as Array<{ name: string }>
  ).map((t) => t.name);

  db.exec(`
    INSERT INTO profiles (id, name) VALUES ('gone', 'Gone'), ('kept', 'Kept');
    INSERT INTO shows (id, profileId, title) VALUES ('gone-show', 'gone', 'A'), ('kept-show', 'kept', 'A');
    INSERT INTO recommendations (id, profileId, title) VALUES ('gone-rec', 'gone', 'B'), ('kept-rec', 'kept', 'B');
    INSERT INTO contacts (id, profileId, name, friendProfileId) VALUES ('gone-contact', 'gone', 'Kept', 'kept'), ('kept-contact', 'kept', 'Gone', 'gone');
    INSERT INTO sync_generations (scopeId, generation) VALUES ('gone', 2);
  `);
  const owned: Array<{ table: string; owners: string[] }> = [];
  const unclassified: string[] = [];
  for (const table of tables) {
    const columns = db.prepare(`PRAGMA table_info(${table})`).all() as ColumnInfo[];
    const owners = columns.map((c) => c.name).filter((name) => OWNER_COLUMNS.includes(name));
    if (owners.length > 0) {
      if (!["shows", "recommendations", "contacts"].includes(table)) {
        insertOwnedRow(table, columns, "gone", 1);
        insertOwnedRow(table, columns, "kept", 2);
      }
      owned.push({ table, owners });
    } else if (!(table in TABLES_WITHOUT_OWNER)) {
      unclassified.push(table);
    }
  }
  assert.deepEqual(unclassified, [], "classify each new table in TABLES_WITHOUT_OWNER");
  // A household send between the two profiles counts as the deleted one's.
  db.prepare(
    "INSERT INTO pending_recommendations (id, senderProfileId, recipientProfileId, shows) VALUES ('to-gone', 'kept', 'gone', '[]')",
  ).run();

  const app = express();
  app.use(express.json());
  app.use(profilesRoutes);
  const server = await new Promise<import("node:http").Server>((resolve) => {
    const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
  });
  try {
    const { port } = server.address() as import("node:net").AddressInfo;
    const response = await fetch(`http://127.0.0.1:${port}/api/profiles/gone`, {
      method: "DELETE",
      headers: { "x-profile-id": "kept" },
    });
    assert.equal(response.status, 200);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }

  for (const { table, owners } of owned) {
    const remaining = db
      .prepare(
        `SELECT ${owners.join(", ")} FROM ${table} WHERE ${owners.map((o) => `${o} = 'gone'`).join(" OR ")}`,
      )
      .all();
    assert.deepEqual(remaining, [], `${table} still has rows for the deleted profile`);
    const others = db
      .prepare(`SELECT COUNT(*) AS count FROM ${table} WHERE ${owners[0]} = 'kept'`)
      .get() as { count: number };
    assert.ok(others.count > 0, `${table} lost the other profile's rows`);
  }
  assert.deepEqual(db.prepare("SELECT id FROM profiles ORDER BY id").all(), [{ id: "kept" }]);
  // The other profile's friend entry for the deleted one belongs to it.
  assert.deepEqual(db.prepare("SELECT id FROM contacts").all(), [{ id: "kept-contact" }]);
  assert.deepEqual(
    db.prepare("SELECT generation FROM sync_generations WHERE scopeId = 'gone'").get(),
    { generation: 2 },
  );
});
