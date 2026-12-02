import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

// When the user started watching a show (src/lib/showStatus.ts): set by the
// first write that has it watched, whatever the path, and merged earliest
// first wherever two copies meet.

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-started-at-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { computeIntegrityHash } = await import("../routes/dataIO");
const routes = [
  (await import("../routes/dataIO")).default,
  (await import("../routes/shows")).default,
  (await import("../routes/sync")).default,
];

// Requests without x-profile-id act as `primary-user`.
const PROFILE = "primary-user";
db.prepare("INSERT INTO profiles (id, name, shareSecret) VALUES (?, 'Primary', 'PRIMARY1')").run(
  PROFILE,
);

const app = express();
app.use(express.json({ limit: "50mb" }));
routes.forEach((route) => app.use(route));
const server = await new Promise<import("node:http").Server>((resolve) => {
  const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
});
const baseUrl = `http://127.0.0.1:${(server.address() as import("node:net").AddressInfo).port}`;

test.after(() => {
  server.close();
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec(
    "DELETE FROM sync_operations; DELETE FROM sync_field_edits; DELETE FROM shows; DELETE FROM episode_marks;",
  );
  db.prepare(
    "INSERT INTO shows (id, userId, profileId, title, status) VALUES ('s', 'local', ?, 'S', 'want-to-watch')",
  ).run(PROFILE);
});

async function send(method: string, url: string, body: Record<string, unknown>) {
  const response = await fetch(`${baseUrl}${url}`, {
    method,
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  return { status: response.status, body: (await response.json()) as any };
}
const startedAt = (id = "s") =>
  (db.prepare("SELECT startedAt FROM shows WHERE id = ?").get(id) as any)?.startedAt;
const logged = () =>
  db.prepare("SELECT entityType, entityId FROM sync_operations ORDER BY sequence").all();

let sent = 0;
async function push(action: string, payload: Record<string, unknown>, createdAt = 5000) {
  const { body } = await send("POST", "/api/sync/push", {
    deviceId: "device",
    cursor: 0,
    operations: [
      {
        operationId: `op-${++sent}`,
        deviceId: "device",
        profileId: PROFILE,
        entityType: "show",
        entityId: payload.id,
        action,
        payload,
        createdAt,
      },
    ],
  });
  return body.errors.map(({ error }: { error: string }) => error);
}

test("the web's first start sets it, and nothing afterwards changes it", async () => {
  const before = Date.now();
  await send("PATCH", "/api/shows/s", { rating: 2 });
  assert.equal(startedAt(), null);
  await send("PATCH", "/api/shows/s", { status: "watching" });
  const first = startedAt();
  assert.ok(first >= before);

  await send("PATCH", "/api/shows/s", { status: "want-to-watch" });
  await send("PATCH", "/api/shows/s", { isArchived: 1, status: "completed" });
  await send("PATCH", "/api/shows/s", { isArchived: 0, status: "watching" });
  assert.equal(startedAt(), first);
  // A later time sent with an edit loses; an earlier one wins.
  await send("PATCH", "/api/shows/s", { startedAt: first + 10 });
  assert.equal(startedAt(), first);
  await send("PATCH", "/api/shows/s", { startedAt: 3 });
  assert.equal(startedAt(), 3);
  assert.equal((await send("PATCH", "/api/shows/s", { startedAt: "soon" })).status, 400);
});

test("marks alone leave it, as they leave the rest of the show", async () => {
  db.exec("UPDATE shows SET status = 'watching'");
  const mark = { seasonNumber: 1, episodeNumber: 2, state: "skipped", updatedAt: 1000 };
  await send("PATCH", "/api/shows/s", { marks: [mark] });
  assert.equal(startedAt(), null);
  assert.deepEqual(logged(), [{ entityType: "episode_mark", entityId: "s:1:2" }]);
});

test("a show added as watching is started, and one to watch later is not", async () => {
  const before = Date.now();
  const add = (id: string, fields: Record<string, unknown>) =>
    send("POST", "/api/shows", { id, title: id, mediaType: "tv", ...fields });
  await add("a", { status: "watching" });
  await add("b", { status: "want-to-watch" });
  await add("c", { status: "watching", startedAt: 7 });
  await add("m", { status: "watching", mediaType: "movie" });
  assert.ok(startedAt("a") >= before);
  assert.deepEqual([startedAt("b"), startedAt("c"), startedAt("m")], [null, 7, null]);
});

test("a device's edit sets it when it was made, and the earlier time wins", async () => {
  assert.deepEqual(await push("update", { id: "s", status: "watching", updatedAt: 5000 }), []);
  assert.equal(startedAt(), 5000);
  // An older edit from another device, which lost every field it brought,
  // still says when that device started.
  assert.deepEqual(
    await push("update", { id: "s", status: "watching", startedAt: 4000, updatedAt: 4000 }, 4000),
    [],
  );
  assert.equal(startedAt(), 4000);
  await push("update", { id: "s", startedAt: 4500, updatedAt: 6000 }, 6000);
  assert.equal(startedAt(), 4000);
});

test("a device's create is started when it is watched", async () => {
  await push("create", { id: "d", title: "D", mediaType: "tv", status: "watching" }, 5000);
  await push(
    "create",
    { id: "e", title: "E", mediaType: "tv", status: "watching", startedAt: 3000 },
    5000,
  );
  await push("create", { id: "f", title: "F", mediaType: "tv", status: "want-to-watch" }, 5000);
  assert.deepEqual([startedAt("d"), startedAt("e"), startedAt("f")], [5000, 3000, null]);
});

test("a merged backup keeps the earlier time, whichever copy is newer", async () => {
  for (const type of ["full", "complete"]) {
    db.exec("UPDATE shows SET status = 'watching', tmdbId = 5, startedAt = 2000, updatedAt = 1");
    const { integrityHash: _, ...backup } = await (
      await fetch(`${baseUrl}/api/export?type=${type}`)
    ).json();
    const restore = async (show: Record<string, unknown>) => {
      const edited = { ...backup, shows: [{ ...backup.shows[0], ...show }] };
      const { status, body } = await send("POST", "/api/import", {
        backup: { ...edited, integrityHash: computeIntegrityHash(edited) },
        strategy: "additive",
      });
      assert.equal(status, 200, JSON.stringify(body));
    };

    await restore({ startedAt: 1000, updatedAt: 0 });
    assert.equal(startedAt(), 1000, type);
    await restore({ startedAt: 1500, updatedAt: 99 });
    assert.equal(startedAt(), 1000, type);
  }
});
