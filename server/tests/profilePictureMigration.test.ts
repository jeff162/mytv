import assert from "node:assert/strict";
import test from "node:test";

const { default: Database } = await import("better-sqlite3");
const { applyMigrations, buildBaseSchema } = await import("../../database-migrations");

const proxied = (seed: string, color: string) =>
  `/api/image-proxy?url=${encodeURIComponent(
    `https://api.dicebear.com/7.x/initials/svg?seed=${encodeURIComponent(seed)}&backgroundColor=${color}`,
  )}`;

// A schema-29 database: profiles still hold a DiceBear avatar URL.
function buildVersion29Database() {
  const db = new Database(":memory:");
  buildBaseSchema(db);
  db.exec(`
    ALTER TABLE profiles DROP COLUMN initials;
    ALTER TABLE profiles DROP COLUMN color;
    ALTER TABLE profiles ADD COLUMN avatar TEXT;
  `);
  db.pragma("user_version = 29");
  const insert = db.prepare("INSERT INTO profiles (id, name, avatar) VALUES (?, ?, ?)");
  // The server's default: the first letters of the first two words.
  insert.run("server-default", "Mary Ann Smith", proxied("MA", "6a1b9a"));
  // The web without typed initials: the whole name as the seed.
  insert.run("web-name", "Jamie Lane", proxied("Jamie Lane", "0277BD"));
  // Typed initials matching the name's own, and ones that differ.
  insert.run("typed-same", "Sid Park", proxied("SP", "00695c"));
  insert.run("typed-own", "Sid Park", proxied("ZZ", "00695c"));
  insert.run("no-avatar", "Nobody", null);
  insert.run("not-a-url", "Odd", "nonsense");
  return db;
}

test("migration 30 reads initials and color out of each avatar URL and drops it", () => {
  const db = buildVersion29Database();
  applyMigrations(db, 30);

  assert.equal(db.pragma("user_version", { simple: true }), 30);
  const rows = db.prepare("SELECT id, initials, color FROM profiles ORDER BY id").all();
  assert.deepEqual(rows, [
    { id: "no-avatar", initials: null, color: "283593" },
    { id: "not-a-url", initials: null, color: "283593" },
    { id: "server-default", initials: "MA", color: "6a1b9a" },
    { id: "typed-own", initials: "ZZ", color: "00695c" },
    { id: "typed-same", initials: null, color: "00695c" },
    { id: "web-name", initials: null, color: "0277bd" },
  ]);
  const columns = (db.prepare("PRAGMA table_info(profiles)").all() as Array<{ name: string }>).map(
    (column) => column.name,
  );
  assert.equal(columns.includes("avatar"), false);
});

test("an upgraded database ends with the same profiles table as a fresh one", () => {
  const upgraded = buildVersion29Database();
  applyMigrations(upgraded, 30);
  const fresh = new Database(":memory:");
  buildBaseSchema(fresh);
  const shape = (db: InstanceType<typeof Database>) =>
    (db.prepare("PRAGMA table_info(profiles)").all() as Array<{ name: string; type: string }>)
      .map((column) => `${column.name} ${column.type}`)
      .sort();
  assert.deepEqual(shape(upgraded), shape(fresh));
});
