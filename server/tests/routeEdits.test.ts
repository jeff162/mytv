import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import type { ShareBundleData } from "../services/share";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-route-edits-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { RECOMMENDATION_SELECT, SHOW_SELECT } = await import("../titles");
const { insertShow } = await import("../rowInserts");
const recommendationsRoutes = (await import("../routes/recommendations")).default;
const contactsRoutes = (await import("../routes/contacts")).default;
const profilesRoutes = (await import("../routes/profiles")).default;
const showsRoutes = (await import("../routes/shows")).default;
const sourcesRoutes = (await import("../routes/sources")).default;
const syncRoutes = (await import("../routes/sync")).default;
const shareRoutes = (await import("../routes/share")).default;
const tmdbRoutes = (await import("../routes/tmdb")).default;
const { buildShareCode, readShareCode, shareMessage } = await import("../services/share");
const { PROFILE_COLORS } = await import("../../src/lib/profileAvatar");

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

// Every request acts as "pat" unless it names another profile.
function fetchAsProfile(url: string, init: RequestInit = {}) {
  return fetch(url, {
    ...init,
    headers: { "x-profile-id": "pat", ...(init.headers as Record<string, string>) },
  });
}

test.beforeEach(() => {
  db.exec(
    "DELETE FROM sync_operations; DELETE FROM sync_devices; DELETE FROM sync_log_floors; DELETE FROM sync_tombstones; DELETE FROM sync_field_edits; DELETE FROM shows; DELETE FROM recommendations; DELETE FROM contacts; DELETE FROM profiles; DELETE FROM received_recommendations; DELETE FROM pending_recommendations;",
  );
  // The profile requests act as when they name no other (fetchAsProfile).
  db.prepare("INSERT INTO profiles (id, name) VALUES ('pat', 'Pat')").run();
  delete process.env.MYTV_SYNC_DEVICE_ACTIVE_DAYS;
});

/** Refreshes as opening the app a day later does. */
function refreshAgedTitles(baseUrl: string): Promise<Response> {
  db.prepare("UPDATE titles SET fetchedAt = fetchedAt - 24 * 60 * 60 * 1000").run();
  return fetchAsProfile(`${baseUrl}/api/shows/refresh`, { method: "POST" });
}

test("web show updates are recorded for device sync pulls", async () => {
  const { server, baseUrl } = await startApp([showsRoutes, syncRoutes]);
  try {
    const createResponse = await fetchAsProfile(`${baseUrl}/api/shows`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        title: "3 Body Problem",
        service: "Netflix",
        tmdbId: 108545,
        currentSeason: 1,
        currentEpisode: 0,
        status: "watching",
        tmdbData: { id: 108545, name: "3 Body Problem" },
      }),
    });
    assert.equal(createResponse.status, 200);
    const created = (await createResponse.json()) as { id: string };

    const patchResponse = await fetchAsProfile(`${baseUrl}/api/shows/${created.id}`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        currentSeason: 1,
        currentEpisode: 8,
        status: "completed",
        isArchived: 1,
        lastAcknowledgedEpisode: "S1E8",
      }),
    });
    assert.equal(patchResponse.status, 200);

    const operations = db
      .prepare(
        "SELECT * FROM sync_operations WHERE entityType = 'show' AND entityId = ? ORDER BY sequence",
      )
      .all(created.id) as Array<{ action: string; deviceId: string; payload: string }>;
    assert.equal(operations.length, 2);
    assert.equal(operations[0].action, "create");
    assert.equal(operations[1].action, "update");
    assert.equal(operations[1].deviceId, "__server__");

    const payload = JSON.parse(operations[1].payload) as Record<string, unknown>;
    assert.equal(payload.currentSeason, 1);
    assert.equal(payload.currentEpisode, 8);
    assert.equal(payload.status, "completed");
    assert.equal(payload.isArchived, true);
    assert.ok(!("tmdbData" in payload), "titles sync on their own");

    const pullResponse = await fetchAsProfile(`${baseUrl}/api/sync/pull?deviceId=phone-1&since=0`);
    assert.equal(pullResponse.status, 200);
    const pullBody = (await pullResponse.json()) as {
      operations: Array<{ entityId: string; action: string }>;
    };
    assert.deepEqual(
      pullBody.operations.map((operation) => [operation.entityId, operation.action]),
      [
        [created.id, "create"],
        [created.id, "update"],
      ],
    );
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a profile's picture is its initials and color, checked by the server", async () => {
  const { server, baseUrl } = await startApp([profilesRoutes]);
  const send = (method: string, url: string, body: unknown) =>
    fetchAsProfile(`${baseUrl}${url}`, {
      method,
      headers: { "content-type": "application/json" },
      body: JSON.stringify(body),
    });
  try {
    // Left out, the initials come from the name and the color is one of
    // the palette's.
    const plain = (await (await send("POST", "/api/profiles", { name: "Ann Lee" })).json()) as {
      id: string;
      initials: string | null;
      color: string;
    };
    assert.equal(plain.initials, null);
    assert.ok(PROFILE_COLORS.some((color) => color.hex === plain.color));

    const chosen = await send("POST", "/api/profiles", {
      name: "Bob",
      initials: " bz ",
      color: "#00695C",
    });
    assert.equal(chosen.status, 200);
    const created = (await chosen.json()) as { id: string; initials: string; color: string };
    assert.deepEqual([created.initials, created.color], ["BZ", "00695c"]);

    assert.equal((await send("POST", "/api/profiles", { name: "C", initials: "abc" })).status, 400);
    assert.equal((await send("POST", "/api/profiles", { name: "C", color: "teal" })).status, 400);
    assert.equal(
      (
        db.prepare("SELECT COUNT(*) AS count FROM profiles WHERE name = 'C'").get() as {
          count: number;
        }
      ).count,
      0,
    );

    // A rename leaves chosen initials alone; null hands them back to the name.
    const renamed = await send("PATCH", `/api/profiles/${created.id}`, { name: "Robert" });
    assert.equal(((await renamed.json()) as { initials: string }).initials, "BZ");
    const cleared = await send("PATCH", `/api/profiles/${created.id}`, { initials: null });
    assert.equal(((await cleared.json()) as { initials: string | null }).initials, null);

    const refused = await send("PATCH", `/api/profiles/${created.id}`, {
      name: "Rob",
      color: "nope",
    });
    assert.equal(refused.status, 400);
    const row = db.prepare("SELECT name, color FROM profiles WHERE id = ?").get(created.id);
    assert.deepEqual(row, { name: "Robert", color: "00695c" });
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("profiles allow duplicate display names and preserve origin metadata", async () => {
  const { server, baseUrl } = await startApp([profilesRoutes]);
  try {
    const firstResponse = await fetchAsProfile(`${baseUrl}/api/profiles`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ name: "Jamie" }),
    });
    assert.equal(firstResponse.status, 200);

    const secondResponse = await fetchAsProfile(`${baseUrl}/api/profiles`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        name: "Jamie",
        ownerKind: "device",
        ownerDeviceId: "device-1",
        ownerDeviceName: "Kitchen tablet",
      }),
    });
    assert.equal(secondResponse.status, 200);
    const created = (await secondResponse.json()) as Record<string, unknown>;
    assert.equal(created.name, "Jamie");
    assert.equal(created.ownerKind, "device");
    assert.equal(created.ownerDeviceId, "device-1");
    assert.equal(created.ownerDeviceName, "Kitchen tablet");

    const rows = db.prepare("SELECT * FROM profiles WHERE name = ?").all("Jamie") as Array<
      Record<string, unknown>
    >;
    assert.equal(rows.length, 2);
    assert.deepEqual(new Set(rows.map((row) => row.ownerKind)), new Set(["server", "device"]));
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("sync pull completes when only same-device operations remain", async () => {
  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const pushResponse = await fetchAsProfile(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        deviceId: "phone-1",
        operations: [
          {
            operationId: "op-phone-1-only",
            deviceId: "phone-1",
            profileId: "pat",
            entityType: "show",
            entityId: "show-phone-1-only",
            action: "create",
            payload: {
              id: "show-phone-1-only",
              title: "Phone only show",
              updatedAt: 1782046800000,
            },
            createdAt: 1782046800000,
          },
        ],
      }),
    });
    assert.equal(pushResponse.status, 200);
    const pushBody = (await pushResponse.json()) as { cursor: number };
    assert.ok(pushBody.cursor > 0);

    const pullResponse = await fetchAsProfile(`${baseUrl}/api/sync/pull?deviceId=phone-1&since=0`);
    assert.equal(pullResponse.status, 200);
    const pullBody = (await pullResponse.json()) as {
      cursor: number;
      latestSequence: number;
      hasMore: boolean;
      operations: unknown[];
    };
    assert.equal(pullBody.cursor, pushBody.cursor);
    assert.equal(pullBody.latestSequence, pushBody.cursor);
    assert.equal(pullBody.hasMore, false);
    assert.deepEqual(pullBody.operations, []);

    const beforeAckDevice = db
      .prepare("SELECT lastPulledSequence FROM sync_devices WHERE deviceId = ?")
      .get("phone-1") as { lastPulledSequence: number };
    assert.equal(beforeAckDevice.lastPulledSequence, 0);

    const ackResponse = await fetchAsProfile(`${baseUrl}/api/sync/devices/phone-1/cursor`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ cursor: pushBody.cursor, deviceName: "Jo's phone" }),
    });
    assert.equal(ackResponse.status, 200);
    const afterAckDevice = db
      .prepare("SELECT lastPulledSequence, name FROM sync_devices WHERE deviceId = ?")
      .get("phone-1") as { lastPulledSequence: number; name: string | null };
    assert.equal(afterAckDevice.lastPulledSequence, pushBody.cursor);
    assert.equal(afterAckDevice.name, "Jo's phone");
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("an emptied log still catches a device that missed purged changes", async () => {
  seedSyncOperation("op-gap-1", "show-gap-1");
  seedSyncOperation("op-gap-2", "show-gap-2");
  const latest = latestSequence();
  seedSyncDevice("phone-current", 0);

  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const ackBody = await acknowledge(baseUrl, "phone-current", latest);
    assert.equal(ackBody.purgedOperations, 2);
    const retained = db.prepare("SELECT COUNT(*) AS count FROM sync_operations").get() as {
      count: number;
    };
    assert.equal(retained.count, 0);

    // A device that never saw the purged changes has a gap...
    const stale = await pull(baseUrl, "phone-new", 0);
    assert.equal(stale.snapshotRequired, true);
    assert.equal(stale.cursor, latest);

    // ...and one that applied them does not, and its cursor does not fall back.
    const current = await pull(baseUrl, "phone-current", latest);
    assert.equal(current.snapshotRequired, false);
    assert.equal(current.cursor, latest);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("active devices hold the sync log purge floor", async () => {
  seedSyncOperation("op-held-1", "show-held-1");
  seedSyncOperation("op-held-2", "show-held-2");
  seedSyncDevice("phone-1", 0);
  seedSyncDevice("phone-2", 0);

  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const ackResponse = await fetchAsProfile(`${baseUrl}/api/sync/devices/phone-1/cursor`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ cursor: 2 }),
    });
    assert.equal(ackResponse.status, 200);
    const ackBody = (await ackResponse.json()) as { purgedOperations: number };
    assert.equal(ackBody.purgedOperations, 0);

    const retained = db.prepare("SELECT COUNT(*) AS count FROM sync_operations").get() as {
      count: number;
    };
    assert.equal(retained.count, 2);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("devices away longer than the window are forgotten and have a gap on return", async () => {
  process.env.MYTV_SYNC_DEVICE_ACTIVE_DAYS = "30";
  seedSyncOperation("op-purge-1", "show-purge-1");
  seedSyncOperation("op-purge-2", "show-purge-2");
  const latest = latestSequence();
  seedSyncDevice("phone-current", 0);
  seedSyncDevice("phone-old", 0, THIRTY_ONE_DAYS_MS);

  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const ackBody = await acknowledge(baseUrl, "phone-current", latest);
    assert.equal(ackBody.purgedOperations, 2);
    assert.equal(
      db.prepare("SELECT deviceId FROM sync_devices WHERE deviceId = ?").get("phone-old"),
      undefined,
    );

    const pullBody = await pull(baseUrl, "phone-old", 0);
    assert.equal(pullBody.snapshotRequired, true);
  } finally {
    delete process.env.MYTV_SYNC_DEVICE_ACTIVE_DAYS;
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a push made before the purge point is refused without applying", async () => {
  seedSyncOperation("op-before-gap", "show-before-gap");
  const latest = latestSequence();
  seedSyncDevice("phone-current", 0);

  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    await acknowledge(baseUrl, "phone-current", latest);

    const stalePush = await pushShowCreate(baseUrl, "phone-old", 0, "show-from-gap");
    assert.equal(stalePush.accepted, 0);
    assert.equal(stalePush.applied, 0);
    assert.equal(stalePush.skipped, 1);
    assert.equal(stalePush.snapshotRequired, true);
    assert.deepEqual(
      stalePush.errors.map((error) => error.operationId),
      ["op-show-from-gap"],
    );
    assert.equal(db.prepare("SELECT id FROM shows WHERE id = ?").get("show-from-gap"), undefined);
    assert.equal(
      db
        .prepare("SELECT operationId FROM sync_operations WHERE operationId = ?")
        .get("op-show-from-gap"),
      undefined,
    );

    const currentPush = await pushShowCreate(baseUrl, "phone-current", latest, "show-current");
    assert.equal(currentPush.applied, 1);
    assert.equal(currentPush.snapshotRequired, false);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("tombstones are pruned with the log they belong to", async () => {
  seedSyncOperation("op-delete-old", "show-deleted-old");
  const oldSequence = latestSequence();
  seedSyncOperation("op-delete-new", "show-deleted-new");
  const newSequence = latestSequence();
  const insertTombstone = db.prepare(
    "INSERT INTO sync_tombstones (profileId, entityType, entityId, deletedAt, operationId) VALUES (?, ?, ?, 1782046800000, ?)",
  );
  insertTombstone.run("pat", "show", "show-deleted-old", "op-delete-old");
  insertTombstone.run("pat", "show", "show-deleted-new", "op-delete-new");
  insertTombstone.run("__household__", "source", "source-deleted", "op-delete-old");
  seedSyncDevice("phone-1", 0);
  seedSyncDevice("phone-2", 0);

  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    await acknowledge(baseUrl, "phone-1", newSequence);
    await acknowledge(baseUrl, "phone-2", oldSequence);

    const remaining = db
      .prepare("SELECT entityId FROM sync_tombstones ORDER BY entityId")
      .all() as Array<{ entityId: string }>;
    assert.deepEqual(
      remaining.map((row) => row.entityId),
      ["show-deleted-new", "source-deleted"],
    );
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a web edit records its fields, so an older device edit to them loses", async () => {
  const { server, baseUrl } = await startApp([showsRoutes, syncRoutes]);
  try {
    const created = (await (
      await fetchAsProfile(`${baseUrl}/api/shows`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ title: "Severance", rating: 3 }),
      })
    ).json()) as { id: string };
    const patched = await fetchAsProfile(`${baseUrl}/api/shows/${created.id}`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ rating: 2 }),
    });
    assert.equal(patched.status, 200);

    // A device's offline edit from before the web's, sent after it.
    const before = Date.now() - 60_000;
    const push = await fetchAsProfile(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        deviceId: "phone-1",
        cursor: latestSequence(),
        operations: [
          {
            operationId: "op-old-rating",
            deviceId: "phone-1",
            profileId: "pat",
            entityType: "show",
            entityId: created.id,
            action: "update",
            payload: { id: created.id, rating: 1, comments: "offline note", updatedAt: before },
            createdAt: before,
          },
        ],
      }),
    });
    assert.equal(push.status, 200);
    assert.deepEqual(
      db.prepare("SELECT rating, comments FROM shows WHERE id = ?").get(created.id),
      { rating: 2, comments: "offline note" },
    );
    // The device is told which of its fields lost, so it can tell its user.
    const pushBody = (await push.json()) as { partial: unknown };
    assert.deepEqual(pushBody.partial, [{ operationId: "op-old-rating", fields: ["rating"] }]);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a recommendation is given its TMDB title, and devices get the whole row", async () => {
  const { server, baseUrl } = await startApp([recommendationsRoutes, syncRoutes]);
  const patch = (id: string, body: unknown, headers: Record<string, string> = {}) =>
    fetchAsProfile(`${baseUrl}/api/recommendations/${id}`, {
      method: "PATCH",
      headers: { "content-type": "application/json", ...headers },
      body: JSON.stringify(body),
    });
  const row = () =>
    db.prepare(`${RECOMMENDATION_SELECT} WHERE recommendations.id = 'rec-m'`).get() as Record<
      string,
      unknown
    >;
  try {
    db.prepare(
      "INSERT INTO recommendations (id, profileId, title, mediaType, notes) VALUES ('rec-m', 'pat', 'kiln', 'movie', 'From Pat')",
    ).run();
    const matched = await patch("rec-m", {
      title: "Kiln",
      tmdbId: 7002,
      posterUrl: "https://image.tmdb.org/t/p/w500/kiln.jpg",
      tmdbData: JSON.stringify({ id: 7002, title: "Kiln" }),
    });
    assert.equal(matched.status, 200);
    assert.equal(row().title, "Kiln");
    assert.equal(row().notes, "From Pat");
    assert.match(String(row().posterUrl), /kiln\.jpg/);

    const operation = db
      .prepare("SELECT action, payload FROM sync_operations WHERE entityId = 'rec-m'")
      .get() as { action: string; payload: string };
    const payload = JSON.parse(operation.payload) as Record<string, unknown>;
    assert.equal(operation.action, "update");
    assert.equal(payload.mediaType, "movie");
    assert.equal(payload.notes, "From Pat");
    assert.equal(payload.tmdbId, 7002);
    assert.ok(!("tmdbData" in payload), "titles sync on their own");

    assert.equal((await patch("rec-m", { title: "kiln", tmdbId: null })).status, 200);
    assert.equal(row().title, "kiln");
    assert.equal(row().tmdbId, null);
    assert.equal(row().tmdbData, null);

    assert.equal((await patch("rec-m", { title: " " })).status, 400);
    assert.equal((await patch("rec-m", { tmdbId: "7002" })).status, 400);
    assert.equal((await patch("gone", { tmdbId: 7002 })).status, 404);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a device syncs its profile's name and picture, newest edit winning per field", async () => {
  const { server, baseUrl } = await startApp([profilesRoutes, syncRoutes]);
  const push = (operations: unknown[]) =>
    fetchAsProfile(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ deviceId: "phone-1", operations }),
    });
  const profileEdit = (operationId: string, payload: Record<string, unknown>, at: number) => ({
    operationId,
    deviceId: "phone-1",
    profileId: "pat",
    entityType: "profile",
    entityId: "pat",
    action: "update",
    payload: { id: "pat", ...payload, updatedAt: at },
    createdAt: at,
  });
  const row = () => db.prepare("SELECT name, initials, color FROM profiles WHERE id = 'pat'").get();
  try {
    // The web renames now; a device's color change from before is sent after.
    const patched = await fetchAsProfile(`${baseUrl}/api/profiles/pat`, {
      method: "PATCH",
      headers: { "content-type": "application/json", "x-profile-id": "pat" },
      body: JSON.stringify({ name: "Web Name" }),
    });
    assert.equal(patched.status, 200);
    const before = Date.now() - 60_000;
    const first = await push([
      profileEdit("op-color", { name: "Old Name", color: "#EF6C00", initials: "pq" }, before),
    ]);
    assert.equal(first.status, 200);
    // The older name lost to the web's; the fields nobody else touched took.
    assert.deepEqual(row(), { name: "Web Name", initials: "PQ", color: "ef6c00" });
    assert.deepEqual(((await first.json()) as { partial: unknown }).partial, [
      { operationId: "op-color", fields: ["name"] },
    ]);

    // A change the server would refuse as an edit is refused as a sync too,
    // and not kept for other devices to pull.
    const refused = await push([profileEdit("op-bad", { color: "teal" }, Date.now())]);
    const refusedBody = (await refused.json()) as { errors: Array<{ operationId: string }> };
    assert.deepEqual(
      refusedBody.errors.map((error) => error.operationId),
      ["op-bad"],
    );
    assert.equal(
      (
        db
          .prepare("SELECT COUNT(*) AS count FROM sync_operations WHERE operationId = 'op-bad'")
          .get() as { count: number }
      ).count,
      0,
    );
    assert.deepEqual(row(), { name: "Web Name", initials: "PQ", color: "ef6c00" });

    // A device edits only the profile it syncs.
    await push([
      { ...profileEdit("op-other", { name: "Hijack" }, Date.now()), entityId: "someone-else" },
    ]);
    assert.equal(
      (db.prepare("SELECT name FROM profiles WHERE id = 'pat'").get() as { name: string }).name,
      "Web Name",
    );
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a sync snapshot returns the profile's rows with the cursor they match", async () => {
  const { server, baseUrl } = await startApp([showsRoutes, contactsRoutes, syncRoutes]);
  try {
    const created = await fetchAsProfile(`${baseUrl}/api/shows`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ title: "Severance", currentSeason: 1, currentEpisode: 0 }),
    });
    assert.equal(created.status, 200);
    const snapshotResponse = await fetchAsProfile(`${baseUrl}/api/sync/snapshot`);
    assert.equal(snapshotResponse.status, 200);
    const snapshot = (await snapshotResponse.json()) as {
      shows: Array<{ title: string }>;
      sources: unknown[];
      recommendations: unknown[];
      contacts: unknown[];
      received: unknown[];
      cursor: number;
      generations: { profile: number; householdSources: number };
    };
    assert.deepEqual(
      snapshot.shows.map((show) => show.title),
      ["Severance"],
    );
    assert.deepEqual(snapshot.contacts, []);
    // The show's creation is the latest change the copy includes.
    assert.equal(snapshot.cursor, latestSequence());
    assert.deepEqual(snapshot.generations, { profile: 0, householdSources: 0 });
    // Reading a snapshot does not register a device.
    const devices = db.prepare("SELECT COUNT(*) AS count FROM sync_devices").get() as {
      count: number;
    };
    assert.equal(devices.count, 0);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a device adds its profile, its data and itself in one step", async () => {
  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const body = addProfileBody("device-profile", "show-from-device");
    const first = await postAddProfile(baseUrl, body);
    assert.equal(first.status, 200);
    const added = (await first.json()) as {
      profile: { id: string; name: string; ownerKind: string };
      applied: number;
      cursor: number;
    };
    assert.equal(added.profile.name, "Jo");
    assert.equal(added.profile.ownerKind, "device");
    assert.equal(added.applied, 1);
    const show = db.prepare("SELECT profileId FROM shows WHERE id = ?").get("show-from-device") as {
      profileId: string;
    };
    assert.equal(show.profileId, "device-profile");
    const device = db
      .prepare("SELECT lastPulledSequence FROM sync_devices WHERE deviceId = ? AND profileId = ?")
      .get("phone-1", "device-profile") as { lastPulledSequence: number };
    assert.equal(device.lastPulledSequence, added.cursor);

    // Another device deletes the show before the repeat arrives.
    const tabletPush = await fetchAsProfile(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-profile-id": "device-profile" },
      body: JSON.stringify({
        deviceId: "tablet-1",
        cursor: added.cursor,
        operations: [
          {
            operationId: "tablet-delete",
            deviceId: "tablet-1",
            profileId: "device-profile",
            entityType: "show",
            entityId: "show-from-device",
            action: "delete",
            payload: { id: "show-from-device", updatedAt: 1782050400000 },
            createdAt: 1782050400000,
          },
        ],
      }),
    });
    assert.equal(((await tabletPush.json()) as { applied: number }).applied, 1);

    // A repeat, as after a lost response, changes nothing, and leaves the
    // device where it was so it still pulls the delete.
    const repeat = await postAddProfile(baseUrl, body);
    assert.equal(repeat.status, 200);
    const repeated = (await repeat.json()) as { applied: number; skipped: number; cursor: number };
    assert.equal(repeated.applied, 0);
    assert.equal(repeated.skipped, 1);
    assert.equal(repeated.cursor, added.cursor);
    const profiles = db
      .prepare("SELECT COUNT(*) AS count FROM profiles WHERE id = ?")
      .get("device-profile") as { count: number };
    assert.equal(profiles.count, 1);
    const pull = await fetchAsProfile(
      `${baseUrl}/api/sync/pull?since=${repeated.cursor}&deviceId=phone-1`,
      {
        headers: { "x-profile-id": "device-profile" },
      },
    );
    const pulled = (await pull.json()) as { operations: Array<{ operationId: string }> };
    assert.deepEqual(
      pulled.operations.map((operation) => operation.operationId),
      ["tablet-delete"],
    );
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a second device adding a profile the server has starts from the beginning", async () => {
  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const first = await postAddProfile(baseUrl, addProfileBody("kept-profile", "show-kept"));
    assert.equal(first.status, 200);

    // Another device that kept the same profile adds it too.
    const second = addProfileBody("kept-profile", "show-kept-elsewhere");
    second.deviceId = "laptop-1";
    (second.operations as Array<Record<string, unknown>>)[0].deviceId = "laptop-1";
    const response = await postAddProfile(baseUrl, second);
    assert.equal(response.status, 200);
    const added = (await response.json()) as { applied: number; cursor: number };
    assert.equal(added.applied, 1);
    assert.equal(added.cursor, 0);
    const device = db
      .prepare("SELECT lastPulledSequence FROM sync_devices WHERE deviceId = ? AND profileId = ?")
      .get("laptop-1", "kept-profile") as { lastPulledSequence: number };
    assert.equal(device.lastPulledSequence, 0);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a refused profile add leaves nothing behind", async () => {
  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const body = addProfileBody("nameless-profile", "show-nameless");
    (body.profile as Record<string, unknown>).name = "  ";
    const response = await postAddProfile(baseUrl, body);
    assert.equal(response.status, 400);
    assert.equal(
      db.prepare("SELECT id FROM profiles WHERE id = ?").get("nameless-profile"),
      undefined,
    );
    assert.equal(db.prepare("SELECT id FROM shows WHERE id = ?").get("show-nameless"), undefined);
    assert.equal(
      db.prepare("SELECT deviceId FROM sync_devices WHERE profileId = ?").get("nameless-profile"),
      undefined,
    );

    // Other sync routes still refuse a profile the server does not have.
    const push = await fetchAsProfile(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-profile-id": "nameless-profile" },
      body: JSON.stringify({ deviceId: "phone-1", cursor: 0, operations: [] }),
    });
    assert.equal(push.status, 404);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("edits to deleted rows and deletes of edited rows are conflicts; stale progress is not", async () => {
  const insertShow = db.prepare(
    `INSERT INTO shows (id, profileId, title, currentSeason, currentEpisode,
       progressVersion, status, createdAt, updatedAt)
     VALUES (?, 'pat', ?, 1, 5, 3, 'watching', 1000, ?)`,
  );
  insertShow.run("show-edited", "Edited elsewhere", 5000);
  insertShow.run("show-progressed", "Progressed elsewhere", 1000);
  db.prepare(
    "INSERT INTO sync_tombstones (profileId, entityType, entityId, deletedAt) VALUES ('pat', 'show', 'show-deleted', 4000)",
  ).run();
  const op = (id: string, entityId: string, action: string, payload: Record<string, unknown>) => ({
    operationId: id,
    deviceId: "phone-1",
    profileId: "pat",
    entityType: "show",
    entityId,
    action,
    payload: { id: entityId, updatedAt: 3000, ...payload },
    createdAt: 3000,
  });

  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const response = await fetchAsProfile(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        deviceId: "phone-1",
        cursor: 0,
        operations: [
          op("op-update-deleted", "show-deleted", "update", { rating: 2 }),
          op("op-delete-edited", "show-edited", "delete", {}),
          op("op-stale-progress", "show-progressed", "update", {
            currentSeason: 1,
            currentEpisode: 2,
            baseVersions: { progress: 1 },
          }),
        ],
      }),
    });
    const body = (await response.json()) as {
      errors: Array<{ operationId: string; error: string }>;
      conflicts: Array<{ operationId: string; error: string }>;
    };
    assert.deepEqual(
      body.conflicts.map((conflict) => conflict.operationId),
      ["op-update-deleted", "op-delete-edited"],
    );
    // The farther position wins by rule, so the device drops its edit.
    assert.deepEqual(
      body.errors.map((error) => error.operationId),
      ["op-stale-progress"],
    );
    assert.ok(db.prepare("SELECT id FROM shows WHERE id = 'show-edited'").get());
    const stored = db
      .prepare("SELECT COUNT(*) AS count FROM sync_operations WHERE deviceId = 'phone-1'")
      .get() as { count: number };
    assert.equal(stored.count, 0);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a refusal comes back as an error; only an operation the server does not understand is kept", async () => {
  const op = (id: string, entityType: string, payload: Record<string, unknown>) => ({
    operationId: id,
    deviceId: "phone-1",
    profileId: "pat",
    entityType,
    entityId: `entity-${id}`,
    action: "create",
    payload: { id: `entity-${id}`, updatedAt: 3000, ...payload },
    createdAt: 3000,
  });

  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const response = await fetchAsProfile(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        deviceId: "phone-1",
        cursor: 0,
        operations: [
          op("op-film", "recommendation", { title: "Arrival", mediaType: "film" }),
          op("op-untitled", "show", { mediaType: "tv" }),
          op("op-paused", "show", { title: "Severance", mediaType: "tv", status: "paused" }),
          op("op-future", "watch_party", { title: "Friday" }),
        ],
      }),
    });
    const body = (await response.json()) as {
      storedOnly: number;
      errors: Array<{ operationId: string }>;
    };
    assert.deepEqual(
      body.errors.map((error) => error.operationId),
      ["op-film", "op-untitled", "op-paused"],
    );
    assert.equal(body.storedOnly, 1);
    const kept = db
      .prepare("SELECT operationId FROM sync_operations WHERE deviceId = 'phone-1'")
      .all();
    assert.deepEqual(kept, [{ operationId: "op-future" }]);
    assert.deepEqual(db.prepare("SELECT COUNT(*) AS count FROM shows").get(), { count: 0 });
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a web source edit from a version changed since is refused; the changes elsewhere stand", async () => {
  db.exec("DELETE FROM sources");
  db.prepare(
    `INSERT INTO sources (id, profileId, name, type, isActive, aliasForSourceId,
       detailsVersion, availabilityVersion, relationshipVersion, updatedAt)
     VALUES (?, 'pat', ?, 'streaming', 1, ?, 1, 1, ?, 1000)`,
  ).run("src-max", "Max", null, 1);
  db.prepare(
    `INSERT INTO sources (id, profileId, name, type, isActive, aliasForSourceId,
       detailsVersion, availabilityVersion, relationshipVersion, updatedAt)
     VALUES (?, 'pat', ?, 'streaming', 1, ?, 1, 1, ?, 1000)`,
  ).run("src-hbo", "HBO Max", "src-max", 2);

  const { server, baseUrl } = await startApp([sourcesRoutes]);
  const patch = (body: Record<string, unknown>) =>
    fetchAsProfile(`${baseUrl}/api/sources/src-hbo`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(body),
    });
  try {
    // The page loaded before another device linked HBO Max to Max.
    const stale = await patch({ aliasForSourceId: null, baseVersions: { relationships: 1 } });
    assert.equal(stale.status, 409);
    assert.equal(
      ((await stale.json()) as { error: string }).error,
      "stale source relationship version",
    );

    // A group the other device did not change is saved.
    const rename = await patch({ name: "HBO", baseVersions: { details: 1 } });
    assert.equal(rename.status, 200);

    const row = db
      .prepare(
        "SELECT name, aliasForSourceId, detailsVersion, relationshipVersion FROM sources WHERE id = 'src-hbo'",
      )
      .get();
    assert.deepEqual(row, {
      name: "HBO",
      aliasForSourceId: "src-max",
      detailsVersion: 2,
      relationshipVersion: 2,
    });
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a source route refuses a type that is not streaming or ota", async () => {
  db.prepare(
    "INSERT INTO sources (id, profileId, name, type, isActive, updatedAt) VALUES ('src-typed', 'pat', 'Antenna', 'ota', 1, 1000)",
  ).run();
  const { server, baseUrl } = await startApp([sourcesRoutes]);
  const send = (method: string, url: string, body: Record<string, unknown>) =>
    fetchAsProfile(`${baseUrl}${url}`, {
      method,
      headers: { "content-type": "application/json" },
      body: JSON.stringify(body),
    });
  try {
    for (const type of [undefined, "cable"]) {
      const created = await send("POST", "/api/sources", { name: "Cable Box", type });
      assert.equal(created.status, 400);
    }
    assert.equal(db.prepare("SELECT 1 FROM sources WHERE name = 'Cable Box'").get(), undefined);
    const edited = await send("PATCH", "/api/sources/src-typed", { type: "cable" });
    assert.equal(edited.status, 400);
    assert.deepEqual(db.prepare("SELECT type FROM sources WHERE id = 'src-typed'").get(), {
      type: "ota",
    });
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a source suspended elsewhere since is no conflict for another suspend", async () => {
  db.exec("DELETE FROM sources");
  db.prepare(
    `INSERT INTO sources (id, profileId, name, type, isActive, suspendedAt,
       detailsVersion, availabilityVersion, relationshipVersion, updatedAt)
     VALUES ('src-max', 'pat', 'Max', 'streaming', 0, 2000, 1, 2, 1, 2000)`,
  ).run();
  seedSyncDevice("phone-1", 0);

  const { server, baseUrl } = await startApp([sourcesRoutes, syncRoutes]);
  try {
    // The page was loaded before another device suspended Max.
    const web = await fetchAsProfile(`${baseUrl}/api/sources/src-max`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ isActive: 0, suspendedAt: 3000, baseVersions: { availability: 1 } }),
    });
    assert.equal(web.status, 200);
    assert.equal(
      ((await web.json()) as { source: { availabilityVersion: number } }).source
        .availabilityVersion,
      2,
    );

    const push = await fetchAsProfile(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        deviceId: "phone-1",
        cursor: 0,
        operations: [
          {
            operationId: "op-suspend",
            deviceId: "phone-1",
            profileId: "pat",
            entityType: "source",
            entityId: "src-max",
            action: "update",
            payload: {
              id: "src-max",
              isActive: false,
              suspendedAt: 4000,
              baseVersions: { availability: 1 },
              updatedAt: 4000,
            },
            createdAt: 4000,
          },
        ],
      }),
    });
    const body = (await push.json()) as {
      applied: number;
      conflicts: unknown[];
      errors: unknown[];
    };
    assert.deepEqual([body.applied, body.conflicts, body.errors], [1, [], []]);

    // The first suspension's date stands.
    assert.deepEqual(
      db
        .prepare(
          "SELECT isActive, suspendedAt, availabilityVersion FROM sources WHERE id = 'src-max'",
        )
        .get(),
      { isActive: 0, suspendedAt: 2000, availabilityVersion: 2 },
    );
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a stale source availability change is refused as a conflict and not broadcast", async () => {
  db.prepare(
    `
    INSERT INTO sources (
      id, profileId, name, type, isActive, availabilityVersion, updatedAt
    )
    VALUES (?, ?, ?, ?, ?, ?, ?)
  `,
  ).run("source-stale-broadcast", "pat", "Shared source", "streaming", 1, 3, 1782043200000);

  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const pushResponse = await fetchAsProfile(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        deviceId: "phone-1",
        operations: [
          {
            operationId: "op-stale-source-availability",
            deviceId: "phone-1",
            profileId: "pat",
            entityType: "source",
            entityId: "source-stale-broadcast",
            action: "update",
            payload: {
              id: "source-stale-broadcast",
              isActive: false,
              baseVersions: { availability: 2 },
              updatedAt: 1782046800000,
            },
            createdAt: 1782046800000,
          },
        ],
      }),
    });
    assert.equal(pushResponse.status, 200);
    const pushBody = (await pushResponse.json()) as Record<string, unknown>;
    // A collision the user decides: kept by the device, not dropped.
    assert.deepEqual(pushBody.errors, []);
    assert.deepEqual(pushBody.conflicts, [
      {
        operationId: "op-stale-source-availability",
        error: "stale source availability version",
        row: db.prepare("SELECT * FROM sources WHERE id = 'source-stale-broadcast'").get(),
      },
    ]);

    const pullResponse = await fetchAsProfile(`${baseUrl}/api/sync/pull?deviceId=phone-2&since=0`);
    assert.equal(pullResponse.status, 200);
    const pullBody = (await pullResponse.json()) as { operations: unknown[] };
    assert.deepEqual(pullBody.operations, []);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("invalid source relationship sync operations are not broadcast", async () => {
  db.prepare(
    `
    INSERT INTO sources (
      id, profileId, name, type, relationshipVersion, updatedAt
    )
    VALUES (?, ?, ?, ?, ?, ?)
  `,
  ).run(
    "source-invalid-broadcast",
    "pat",
    "Invalid relationship source",
    "streaming",
    1,
    1782043200000,
  );

  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const pushResponse = await fetchAsProfile(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        deviceId: "phone-1",
        operations: [
          {
            operationId: "op-invalid-source-relationship",
            deviceId: "phone-1",
            profileId: "pat",
            entityType: "source",
            entityId: "source-invalid-broadcast",
            action: "update",
            payload: {
              id: "source-invalid-broadcast",
              aliasForSourceId: "source-invalid-broadcast",
              baseVersions: { relationships: 1 },
              updatedAt: 1782046800000,
            },
            createdAt: 1782046800000,
          },
        ],
      }),
    });
    assert.equal(pushResponse.status, 200);
    const pushBody = (await pushResponse.json()) as Record<string, unknown>;
    assert.equal(pushBody.accepted, 1);
    assert.equal(pushBody.skipped, 1);

    const pullResponse = await fetchAsProfile(`${baseUrl}/api/sync/pull?deviceId=phone-2&since=0`);
    assert.equal(pullResponse.status, 200);
    const pullBody = (await pullResponse.json()) as { operations: unknown[] };
    assert.deepEqual(pullBody.operations, []);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("duplicate source name sync operations are not broadcast", async () => {
  db.prepare(
    `
    INSERT INTO sources (
      id, profileId, name, type, updatedAt
    )
    VALUES (?, ?, ?, ?, ?)
  `,
  ).run("source-duplicate-existing", "pat", "Netflix", "streaming", 1782043200000);

  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const pushResponse = await fetchAsProfile(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        deviceId: "phone-1",
        operations: [
          {
            operationId: "op-duplicate-source-name",
            deviceId: "phone-1",
            profileId: "pat",
            entityType: "source",
            entityId: "source-duplicate-name",
            action: "create",
            payload: {
              id: "source-duplicate-name",
              name: "netflix",
              type: "streaming",
              updatedAt: 1782046800000,
            },
            createdAt: 1782046800000,
          },
        ],
      }),
    });
    assert.equal(pushResponse.status, 200);
    const pushBody = (await pushResponse.json()) as Record<string, unknown>;
    assert.equal(pushBody.accepted, 1);
    assert.equal(pushBody.skipped, 1);

    const pullResponse = await fetchAsProfile(`${baseUrl}/api/sync/pull?deviceId=phone-2&since=0`);
    assert.equal(pullResponse.status, 200);
    const pullBody = (await pullResponse.json()) as { operations: unknown[] };
    assert.deepEqual(pullBody.operations, []);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("contact creation requires a name", async () => {
  const { server, baseUrl } = await startApp([contactsRoutes]);
  try {
    for (const body of [
      { friendProfileId: "friend-1" },
      { name: "   ", friendProfileId: "friend-1" },
    ]) {
      const response = await fetchAsProfile(`${baseUrl}/api/contacts`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify(body),
      });
      assert.equal(response.status, 400);
      assert.match(((await response.json()) as { error: string }).error, /name is required/i);
    }
    const count = db.prepare("SELECT COUNT(*) AS count FROM contacts").get() as { count: number };
    assert.equal(count.count, 0);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a profile cannot add or edit itself as its own friend", async () => {
  const { server, baseUrl } = await startApp([contactsRoutes]);
  try {
    db.prepare("INSERT INTO profiles (id, name) VALUES ('self-friend', 'Pat')").run();
    const headers = { "content-type": "application/json", "x-profile-id": "self-friend" };
    const createSelf = await fetchAsProfile(`${baseUrl}/api/contacts`, {
      method: "POST",
      headers,
      body: JSON.stringify({ name: "Me", friendProfileId: " self-friend " }),
    });
    assert.equal(createSelf.status, 400);
    assert.equal(
      db.prepare("SELECT 1 FROM contacts WHERE profileId = 'self-friend'").get(),
      undefined,
    );

    const created = (await (
      await fetchAsProfile(`${baseUrl}/api/contacts`, {
        method: "POST",
        headers,
        body: JSON.stringify({ name: "Pat", friendProfileId: "pat-profile" }),
      })
    ).json()) as { id: string };
    const patchSelf = await fetchAsProfile(`${baseUrl}/api/contacts/${created.id}`, {
      method: "PATCH",
      headers,
      body: JSON.stringify({ friendProfileId: "self-friend" }),
    });
    assert.equal(patchSelf.status, 400);
    assert.deepEqual(
      db.prepare("SELECT friendProfileId FROM contacts WHERE id = ?").get(created.id),
      { friendProfileId: "pat-profile" },
    );
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("contact patch preserves omitted fields and clears explicit nulls", async () => {
  const { server, baseUrl } = await startApp([contactsRoutes]);
  try {
    const createResponse = await fetchAsProfile(`${baseUrl}/api/contacts`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        name: "Original contact",
        friendProfileId: "friend-original",
      }),
    });
    assert.equal(createResponse.status, 200);
    const created = (await createResponse.json()) as { id: string };

    const patchResponse = await fetchAsProfile(`${baseUrl}/api/contacts/${created.id}`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        name: "Updated contact",
        friendProfileId: null,
      }),
    });
    assert.equal(patchResponse.status, 200);

    const row = db.prepare("SELECT * FROM contacts WHERE id = ?").get(created.id) as
      Record<string, unknown> | undefined;
    assert.ok(row);
    assert.equal(row?.name, "Updated contact");
    assert.equal(row?.friendProfileId, null);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

function seedSyncOperation(operationId: string, entityId: string) {
  const timestamp = 1782046800000;
  db.prepare(
    `
    INSERT INTO sync_operations (
      operationId,
      profileId,
      deviceId,
      entityType,
      entityId,
      action,
      payload,
      createdAt,
      appliedAt
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    operationId,
    "pat",
    "__server__",
    "show",
    entityId,
    "update",
    JSON.stringify({ id: entityId, title: entityId }),
    timestamp,
    timestamp,
  );
}

function latestSequence(): number {
  return (
    db.prepare("SELECT MAX(sequence) AS sequence FROM sync_operations").get() as {
      sequence: number;
    }
  ).sequence;
}

async function acknowledge(baseUrl: string, deviceId: string, cursor: number) {
  const response = await fetchAsProfile(`${baseUrl}/api/sync/devices/${deviceId}/cursor`, {
    method: "PATCH",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ cursor }),
  });
  assert.equal(response.status, 200);
  return (await response.json()) as { purgedOperations: number };
}

async function pull(baseUrl: string, deviceId: string, since: number) {
  const response = await fetchAsProfile(
    `${baseUrl}/api/sync/pull?deviceId=${deviceId}&since=${since}`,
  );
  assert.equal(response.status, 200);
  return (await response.json()) as { snapshotRequired: boolean; cursor: number };
}

async function pushShowCreate(baseUrl: string, deviceId: string, cursor: number, showId: string) {
  const response = await fetchAsProfile(`${baseUrl}/api/sync/push`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({
      deviceId,
      cursor,
      operations: [
        {
          operationId: `op-${showId}`,
          deviceId,
          profileId: "pat",
          entityType: "show",
          entityId: showId,
          action: "create",
          payload: { id: showId, title: showId, updatedAt: 1782046800000 },
          createdAt: 1782046800000,
        },
      ],
    }),
  });
  assert.equal(response.status, 200);
  return (await response.json()) as {
    accepted: number;
    applied: number;
    skipped: number;
    snapshotRequired: boolean;
    errors: Array<{ operationId: string; error: string }>;
  };
}

function addProfileBody(profileId: string, showId: string): Record<string, unknown> {
  return {
    deviceId: "phone-1",
    deviceName: "Jo's phone",
    profile: {
      id: profileId,
      name: "Jo",
      ownerKind: "device",
      ownerDeviceId: "phone-1",
      ownerDeviceName: "Jo's phone",
    },
    operations: [
      {
        operationId: `op-${showId}`,
        deviceId: "phone-1",
        profileId,
        entityType: "show",
        entityId: showId,
        action: "create",
        payload: { id: showId, title: "From the device", updatedAt: 1782046800000 },
        createdAt: 1782046800000,
      },
    ],
  };
}

function postAddProfile(baseUrl: string, body: Record<string, unknown>) {
  return fetchAsProfile(`${baseUrl}/api/sync/profiles`, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "x-profile-id": (body.profile as { id: string }).id,
    },
    body: JSON.stringify(body),
  });
}

const THIRTY_ONE_DAYS_MS = 31 * 24 * 60 * 60 * 1000;

function seedSyncDevice(deviceId: string, lastPulledSequence: number, lastSeenAgoMs = 0) {
  const now = Date.now();
  db.prepare(
    `
    INSERT INTO sync_devices (
      deviceId,
      profileId,
      name,
      lastPulledSequence,
      createdAt,
      updatedAt,
      lastSeenAt
    )
    VALUES (?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    deviceId,
    "pat",
    deviceId,
    lastPulledSequence,
    now,
    now - lastSeenAgoMs,
    now - lastSeenAgoMs,
  );
}

async function startApp(routes: Array<express.Router>) {
  const app = express();
  app.use(express.json());
  routes.forEach((route) => app.use(route));

  const server = await new Promise<import("node:http").Server>((resolve) => {
    const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
  });

  const address = server.address();
  if (!address || typeof address === "string") {
    throw new Error("Expected in-process server address");
  }

  return {
    server,
    baseUrl: `http://127.0.0.1:${address.port}`,
  };
}

test("sync push refuses operations whose timestamps are not epoch milliseconds", async () => {
  seedSyncDevice("phone-1", 0);
  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const operation = (operationId: string, overrides: Record<string, unknown>) => ({
      operationId,
      deviceId: "phone-1",
      profileId: "pat",
      entityType: "show",
      entityId: `show-${operationId}`,
      action: "create",
      payload: { id: `show-${operationId}`, title: "Old app show", updatedAt: 1782046800000 },
      createdAt: 1782046800000,
      ...overrides,
    });
    const pushResponse = await fetchAsProfile(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        deviceId: "phone-1",
        operations: [
          // An app older than schema 20 sends ISO text.
          operation("iso-created", { createdAt: "2026-06-21T13:00:00.000Z" }),
          operation("iso-payload", {
            payload: {
              id: "show-iso-payload",
              title: "Old app show",
              lastWatchedAt: "2026-06-21T13:00:00.000Z",
            },
          }),
          operation("valid", {}),
        ],
      }),
    });
    assert.equal(pushResponse.status, 200);
    const pushBody = (await pushResponse.json()) as {
      applied: number;
      errors: Array<{ operationId: string; error: string }>;
    };
    assert.equal(pushBody.applied, 1);
    assert.deepEqual(
      pushBody.errors.map((error) => error.operationId),
      ["iso-created", "iso-payload"],
    );
    assert.match(pushBody.errors[0].error, /epoch milliseconds/);

    const stored = db.prepare("SELECT operationId FROM sync_operations ORDER BY sequence").all();
    assert.deepEqual(stored, [{ operationId: "valid" }]);
    const shows = db.prepare("SELECT id FROM shows").all();
    assert.deepEqual(shows, [{ id: "show-valid" }]);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("show edits refuse a lastWatchedAt that is not epoch milliseconds", async () => {
  const { server, baseUrl } = await startApp([showsRoutes]);
  try {
    const createResponse = await fetchAsProfile(`${baseUrl}/api/shows`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        title: "Severance",
        currentSeason: 1,
        currentEpisode: 1,
        status: "watching",
      }),
    });
    const { id } = (await createResponse.json()) as { id: string };

    const response = await fetchAsProfile(`${baseUrl}/api/shows/${id}`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ currentEpisode: 2, lastWatchedAt: "2026-06-21T13:00:00.000Z" }),
    });

    assert.equal(response.status, 400);
    const row = db.prepare("SELECT currentEpisode, lastWatchedAt FROM shows WHERE id = ?").get(id);
    assert.deepEqual(row, { currentEpisode: 1, lastWatchedAt: null });
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("web progress edits follow the same stale-version rule as sync push", async () => {
  const { server, baseUrl } = await startApp([showsRoutes]);
  const patch = (id: string, body: unknown) =>
    fetchAsProfile(`${baseUrl}/api/shows/${id}`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(body),
    });
  const progress = (id: string) =>
    db.prepare("SELECT currentEpisode, progressVersion FROM shows WHERE id = ?").get(id);
  try {
    const createResponse = await fetchAsProfile(`${baseUrl}/api/shows`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        title: "Below Deck",
        currentSeason: 13,
        currentEpisode: 0,
        status: "watching",
      }),
    });
    const { id } = (await createResponse.json()) as { id: string };
    // Another device marks episode 1 watched; the page still shows version 1.
    assert.equal(
      (await patch(id, { currentEpisode: 1, baseVersions: { progress: 1 } })).status,
      200,
    );
    assert.deepEqual(progress(id), { currentEpisode: 1, progressVersion: 2 });

    // The page, still on version 1, marks episode 1 again: not ahead, so rejected,
    // and the reply carries the server copy.
    const stale = await patch(id, { currentEpisode: 1, baseVersions: { progress: 1 } });
    assert.equal(stale.status, 409);
    const body = (await stale.json()) as { error: string; show: { currentEpisode: number } };
    assert.equal(body.error, "stale show progress version");
    assert.equal(body.show.currentEpisode, 1);

    // A stale edit that moves backwards is rejected too.
    assert.equal(
      (await patch(id, { currentEpisode: 0, baseVersions: { progress: 1 } })).status,
      409,
    );
    assert.deepEqual(progress(id), { currentEpisode: 1, progressVersion: 2 });

    // A stale edit that moves farther ahead still wins.
    assert.equal(
      (await patch(id, { currentEpisode: 3, baseVersions: { progress: 1 } })).status,
      200,
    );
    assert.deepEqual(progress(id), { currentEpisode: 3, progressVersion: 3 });

    // The client cannot set the version itself.
    assert.equal((await patch(id, { progressVersion: 99, comments: "great" })).status, 200);
    assert.deepEqual(progress(id), { currentEpisode: 3, progressVersion: 3 });

    // An edit without a base version (an older page) is not checked.
    assert.equal((await patch(id, { currentEpisode: 2 })).status, 200);
    assert.deepEqual(progress(id), { currentEpisode: 2, progressVersion: 4 });
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("share codes are readable and import only from friends", async () => {
  const { server, baseUrl } = await startApp([profilesRoutes, contactsRoutes, shareRoutes]);
  try {
    const createProfile = async (name: string) => {
      const response = await fetchAsProfile(`${baseUrl}/api/profiles`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ name }),
      });
      return ((await response.json()) as { id: string }).id;
    };
    const aliceId = await createProfile("Alice");
    const bobId = await createProfile("Bob");
    const carolId = await createProfile("Carol");
    db.prepare(
      "INSERT INTO shows (id, profileId, title, service, tmdbId) VALUES ('show-1', ?, 'Severance', 'Apple TV+', 95396)",
    ).run(aliceId);
    await fetchAsProfile(`${baseUrl}/api/contacts`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-profile-id": bobId },
      body: JSON.stringify({ name: "Alice", friendProfileId: aliceId }),
    });

    const bundleResponse = await fetchAsProfile(`${baseUrl}/api/share/bundle`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-profile-id": aliceId },
      body: JSON.stringify({ showIds: ["show-1"] }),
    });
    assert.equal(bundleResponse.status, 200);
    const { payload, bundle } = (await bundleResponse.json()) as {
      payload: string;
      bundle: { senderName: string; shows: unknown[]; timestamp: number };
    };

    // The message names the shows for a reader without MyTV, and the bundle
    // the client previews is exactly what the code holds.
    assert.match(payload, /^Alice recommends:\n• Severance \(Apple TV\+\)\n/);
    const read = readShareCode(payload);
    assert.ok(read.ok);
    assert.equal(read.code.senderId, aliceId);
    assert.deepEqual(
      { senderName: read.code.senderName, shows: read.code.shows, timestamp: read.code.timestamp },
      bundle,
    );

    const importAs = (profileId: string) =>
      fetchAsProfile(`${baseUrl}/api/share/import`, {
        method: "POST",
        headers: { "content-type": "application/json", "x-profile-id": profileId },
        body: JSON.stringify({ payload, dryRun: false }),
      });
    const bobImport = await importAs(bobId);
    assert.equal(bobImport.status, 200);
    assert.equal(((await bobImport.json()) as { count: number }).count, 1);

    // Carol isn't Alice's friend: the refusal names Alice so the client can
    // offer to add her from the code.
    const carolImport = await importAs(carolId);
    assert.equal(carolImport.status, 401);
    const refusal = (await carolImport.json()) as Record<string, unknown>;
    assert.equal(refusal.unrecognizedProfileId, aliceId);
    assert.equal(refusal.senderName, "Alice");
    assert.equal(
      (
        db
          .prepare("SELECT COUNT(*) AS count FROM recommendations WHERE profileId = ?")
          .get(carolId) as { count: number }
      ).count,
      0,
    );
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

// A code damaged on the way is refused whole, rather than importing what
// survived or a title someone's chat app changed.
test("a share code changed on the way is refused", async () => {
  const { server, baseUrl } = await startApp([shareRoutes]);
  try {
    db.prepare(
      "INSERT INTO contacts (id, profileId, name, friendProfileId) VALUES ('contact-alice', 'pat', 'Alice', 'alice-profile')",
    ).run();
    const code = buildShareCode("alice-profile", {
      senderName: "Alice",
      shows: [{ title: "Severance", mediaType: "tv", tmdbId: 95396 }],
      timestamp: 0,
    });
    const armor = (json: unknown) =>
      `-----BEGIN MYTV BUNDLE-----\n${Buffer.from(JSON.stringify(json)).toString("base64")}\n-----END MYTV BUNDLE-----`;
    const send = (payload: unknown) =>
      fetchAsProfile(`${baseUrl}/api/share/import`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ payload, dryRun: false }),
      });

    const edited = { ...code, shows: [{ ...code.shows[0], title: "Severence" }] };
    const message = shareMessage(code);
    const block = message.split("\n").at(-2)!;
    const truncated = message.replace(block, block.slice(0, -12));
    for (const payload of [armor(edited), edited, truncated]) {
      const response = await send(payload);
      assert.equal(response.status, 400);
      assert.match(String(((await response.json()) as { error: string }).error), /corrupted/);
    }
    assert.equal(
      (db.prepare("SELECT COUNT(*) AS count FROM recommendations").get() as { count: number })
        .count,
      0,
    );

    assert.equal((await send(message)).status, 200);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

// Importing your own code is refused, even when an old friend entry names
// this profile itself.
test("a profile's own share code is refused", async () => {
  const { server, baseUrl } = await startApp([shareRoutes]);
  try {
    db.prepare(
      "INSERT INTO contacts (id, profileId, name, friendProfileId) VALUES ('contact-me', 'pat', 'Colin', 'pat')",
    ).run();
    const code = buildShareCode("pat", {
      senderName: "Jamie",
      shows: [{ title: "Severance", mediaType: "tv", tmdbId: 95396 }],
      timestamp: 0,
    });
    const response = await fetchAsProfile(`${baseUrl}/api/share/import`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ payload: shareMessage(code), dryRun: true }),
    });
    assert.equal(response.status, 400);
    const body = (await response.json()) as { error: string; refusedCode: boolean };
    assert.match(body.error, /You generated this bundle/);
    assert.equal(body.refusedCode, true);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

// The preview and the import follow the same rules: shows already in the
// recommendations or library are skipped, and a show this friend sent
// before comes through again (a deliberate re-send), called out in the
// preview. Every receipt is recorded and logged for device sync.
test("share import preview and import agree on duplicates and re-sends", async () => {
  const { server, baseUrl } = await startApp([shareRoutes]);
  try {
    db.prepare(
      "INSERT INTO contacts (id, profileId, name, friendProfileId) VALUES ('contact-alice', 'pat', 'Alice', 'alice-profile')",
    ).run();
    db.prepare(
      "INSERT INTO recommendations (id, profileId, title, tmdbId) VALUES ('rec-bear', 'pat', 'The Bear', 136315)",
    ).run();
    // Alice sent Shogun before; that recommendation has since been deleted.
    // The row predates schema 22's title, so it matches by TMDB id.
    db.prepare(
      "INSERT INTO received_recommendations (id, profileId, tmdbId, contactId, friendProfileId) VALUES ('old-receipt', 'pat', 126308, 'contact-alice', 'alice-profile')",
    ).run();

    const payload = shareMessage(
      buildShareCode("alice-profile", {
        senderName: "Alice",
        shows: [
          { title: "Severance", service: "Apple TV+", tmdbId: 95396, posterUrl: null },
          { title: "the bear", service: "Hulu", tmdbId: null, posterUrl: null },
          { title: "Shogun", service: "Hulu", tmdbId: 126308, posterUrl: null },
        ],
        timestamp: 1782864000000,
      }),
    );
    const send = async (dryRun: boolean) => {
      const response = await fetchAsProfile(`${baseUrl}/api/share/import`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ payload, dryRun }),
      });
      assert.equal(response.status, 200);
      return (await response.json()) as Record<string, unknown>;
    };

    const preview = await send(true);
    assert.equal(preview.newCount, 1);
    assert.equal(preview.receivedBeforeCount, 1);
    assert.equal(preview.duplicateCount, 1);

    const imported = await send(false);
    assert.equal(imported.count, 2);
    const titles = (
      db
        .prepare("SELECT title FROM recommendations WHERE profileId = 'pat' ORDER BY title")
        .all() as Array<{ title: string }>
    ).map((row) => row.title);
    assert.deepEqual(titles, ["Severance", "Shogun", "The Bear"]);

    const receivedResponse = await fetchAsProfile(`${baseUrl}/api/share/received`);
    const received = (await receivedResponse.json()) as Array<Record<string, unknown>>;
    assert.equal(received.length, 4);
    assert.ok(received.every((row) => row.friendProfileId === "alice-profile"));

    const logged = db
      .prepare(
        "SELECT entityType, COUNT(*) AS count FROM sync_operations GROUP BY entityType ORDER BY entityType",
      )
      .all() as Array<{ entityType: string; count: number }>;
    assert.deepEqual(logged, [
      { entityType: "received", count: 3 },
      { entityType: "recommendation", count: 2 },
      { entityType: "recommender", count: 3 },
    ]);
    // Alice recommended all three, the duplicate too, as the friend.
    assert.deepEqual(
      recommenderRowsOf("pat").map((row) => [row.title, row.contactId, row.name]),
      [
        ["Severance", "contact-alice", "Alice"],
        ["Shogun", "contact-alice", "Alice"],
        ["The Bear", "contact-alice", "Alice"],
      ],
    );

    // Everything is a recommendation now, so a second import adds nothing.
    const again = await send(true);
    assert.equal(again.duplicateCount, 3);
    assert.equal(again.newCount, 0);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

// TMDB numbers movies and TV separately, so a shared movie is a new title
// even with a library show's TMDB id or a recommendation's title, and a
// code with a title of no known media type is refused whole.
test("a shared movie is not the TV show with its TMDB id or title", async () => {
  const { server, baseUrl } = await startApp([shareRoutes]);
  try {
    db.exec(`
      INSERT INTO contacts (id, profileId, name, friendProfileId)
        VALUES ('contact-alice', 'pat', 'Alice', 'alice-profile');
      INSERT INTO shows (id, profileId, title, tmdbId)
        VALUES ('show-severance', 'pat', 'Severance', 95396);
      INSERT INTO recommendations (id, profileId, title, tmdbId)
        VALUES ('rec-fargo', 'pat', 'Fargo', 60622);
    `);
    const code = (shows: ShareBundleData["shows"]) =>
      shareMessage(buildShareCode("alice-profile", { senderName: "Alice", shows, timestamp: 0 }));
    const send = (payload: string) =>
      fetchAsProfile(`${baseUrl}/api/share/import`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ payload, dryRun: false }),
      });

    const imported = await send(
      code([
        { title: "Heat", mediaType: "movie", tmdbId: 95396 },
        { title: "Fargo", mediaType: "movie", tmdbId: 275 },
        // No media type is TV, so the library show it is.
        { title: "Severance", tmdbId: 95396 },
      ]),
    );
    assert.equal(imported.status, 200);
    assert.equal(((await imported.json()) as { count: number }).count, 2);
    assert.deepEqual(
      db
        .prepare(
          "SELECT title, mediaType, tmdbId FROM recommendations WHERE profileId = 'pat' ORDER BY title, mediaType",
        )
        .all(),
      [
        { title: "Fargo", mediaType: "movie", tmdbId: 275 },
        { title: "Fargo", mediaType: "tv", tmdbId: 60622 },
        { title: "Heat", mediaType: "movie", tmdbId: 95396 },
      ],
    );
    assert.deepEqual(
      db
        .prepare(
          "SELECT title, mediaType FROM received_recommendations WHERE profileId = 'pat' ORDER BY title, mediaType",
        )
        .all(),
      [
        { title: "Fargo", mediaType: "movie" },
        { title: "Heat", mediaType: "movie" },
        { title: "Severance", mediaType: "tv" },
      ],
    );

    const unreadable = await send(
      code([
        { title: "Dune", mediaType: "movie", tmdbId: 438631 },
        { title: "Someone", mediaType: "person" as never, tmdbId: 1 },
      ]),
    );
    assert.equal(unreadable.status, 400);
    assert.equal(
      (
        db.prepare("SELECT COUNT(*) AS count FROM recommendations WHERE title = 'Dune'").get() as {
          count: number;
        }
      ).count,
      0,
    );
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

// A profile's recommender rows, each with its parent's title.
function recommenderRowsOf(profileId: string) {
  return db
    .prepare(
      `SELECT r.parentKind, COALESCE(s.title, rec.title) AS title, r.contactId, r.name
       FROM recommenders r
       LEFT JOIN shows s ON r.parentKind = 'show' AND s.id = r.parentId
       LEFT JOIN recommendations rec ON r.parentKind = 'recommendation' AND rec.id = r.parentId
       WHERE r.profileId = ? ORDER BY title`,
    )
    .all(profileId) as Array<{
    parentKind: string;
    title: string;
    contactId: string | null;
    name: string;
  }>;
}

// A household send is accepted the way a share code from the sender is
// imported: duplicates (including library shows) are skipped, every show
// is recorded as received from the sender, and what it creates is logged
// for device sync. A failure leaves the item pending with nothing imported.
test("household inbox accept follows the share import rules", async () => {
  const { server, baseUrl } = await startApp([shareRoutes]);
  try {
    db.prepare(
      "INSERT INTO profiles (id, name) VALUES ('alice', 'Alice'), ('bob', 'Bob'), ('carol', 'Carol')",
    ).run();
    db.prepare(
      `INSERT INTO shows (id, profileId, title, service, tmdbId) VALUES
        ('a-severance', 'alice', 'Severance', 'Apple TV+', 95396),
        ('a-bear', 'alice', 'The Bear', 'Hulu', 136315),
        ('a-shogun', 'alice', 'Shogun', 'Hulu', 126308),
        ('a-andor', 'alice', 'Andor', 'Disney+', 83867)`,
    ).run();
    // Carol has Alice as a friend under her own name for her.
    db.prepare(
      "INSERT INTO contacts (id, profileId, name, friendProfileId) VALUES ('c-alice', 'carol', 'Mom', 'alice')",
    ).run();

    const asProfile = (profileId: string) => ({
      "content-type": "application/json",
      "x-profile-id": profileId,
    });
    const sendResponse = await fetchAsProfile(`${baseUrl}/api/share/send-local`, {
      method: "POST",
      headers: asProfile("alice"),
      body: JSON.stringify({
        shows: db
          .prepare(
            "SELECT id, title, service, tmdbId FROM shows WHERE profileId = 'alice' ORDER BY rowid",
          )
          .all(),
        recipientProfileIds: ["bob", "carol"],
      }),
    });
    assert.equal(sendResponse.status, 200);
    // Alice deletes Andor before anyone accepts. The send carries its own
    // copy, as a share code does, so Andor still arrives.
    db.prepare("DELETE FROM shows WHERE id = 'a-andor'").run();
    // Bob adds two of the shows himself after the send. A send leaves out
    // what the recipient already has, so only later additions reach accept.
    db.prepare(
      "INSERT INTO shows (id, profileId, title, service, tmdbId) VALUES ('b-bear', 'bob', 'The Bear', 'Hulu', 136315)",
    ).run();
    db.prepare(
      "INSERT INTO recommendations (id, profileId, title, tmdbId) VALUES ('b-rec-shogun', 'bob', 'Shogun', 126308)",
    ).run();

    const inboxOf = async (profileId: string) => {
      const response = await fetchAsProfile(`${baseUrl}/api/share/inbox`, {
        headers: asProfile(profileId),
      });
      return (await response.json()) as Array<{
        id: string;
        senderName: string;
        shows: Array<{ title: string; existing: string | null }>;
      }>;
    };
    const accept = (profileId: string, id: string) =>
      fetchAsProfile(`${baseUrl}/api/share/inbox/${id}/accept`, {
        method: "POST",
        headers: asProfile(profileId),
      });

    const [bobItem] = await inboxOf("bob");
    assert.equal(bobItem.senderName, "Alice");
    // Each show says what Bob already has that the accept will skip it for.
    assert.deepEqual(
      bobItem.shows.map((show) => [show.title, show.existing]),
      [
        ["Severance", null],
        ["The Bear", "watching"],
        ["Shogun", "recommendation"],
        ["Andor", null],
      ],
    );

    // A failure partway through leaves the item pending and nothing written.
    db.exec(
      "CREATE TEMP TRIGGER fail_rec BEFORE INSERT ON recommendations BEGIN SELECT RAISE(ABORT, 'forced'); END",
    );
    assert.equal((await accept("bob", bobItem.id)).status, 500);
    db.exec("DROP TRIGGER fail_rec");
    assert.equal((await inboxOf("bob")).length, 1);
    assert.equal(
      (
        db.prepare("SELECT COUNT(*) AS count FROM received_recommendations").get() as {
          count: number;
        }
      ).count,
      0,
    );
    assert.equal(
      (db.prepare("SELECT COUNT(*) AS count FROM sync_operations").get() as { count: number })
        .count,
      0,
    );

    const bobAccept = await accept("bob", bobItem.id);
    assert.equal(bobAccept.status, 200);
    assert.deepEqual(await bobAccept.json(), { success: true, importedCount: 2, skippedCount: 2 });
    const bobRecs = db
      .prepare("SELECT title FROM recommendations WHERE profileId = 'bob' ORDER BY title")
      .all();
    assert.deepEqual(bobRecs, [{ title: "Andor" }, { title: "Severance" }, { title: "Shogun" }]);
    const bobReceived = db
      .prepare(
        "SELECT title, friendProfileId FROM received_recommendations WHERE profileId = 'bob' ORDER BY title",
      )
      .all();
    assert.deepEqual(bobReceived, [
      { title: "Andor", friendProfileId: "alice" },
      { title: "Severance", friendProfileId: "alice" },
      { title: "Shogun", friendProfileId: "alice" },
      { title: "The Bear", friendProfileId: "alice" },
    ]);
    const logged = db
      .prepare(
        "SELECT entityType, COUNT(*) AS count FROM sync_operations WHERE profileId = 'bob' GROUP BY entityType ORDER BY entityType",
      )
      .all();
    assert.deepEqual(logged, [
      { entityType: "received", count: 4 },
      { entityType: "recommendation", count: 2 },
      { entityType: "recommender", count: 4 },
    ]);
    // Alice is recorded as recommending every show, the ones Bob already
    // had too; she is not his friend, so by name.
    assert.deepEqual(recommenderRowsOf("bob"), [
      { parentKind: "recommendation", title: "Andor", contactId: null, name: "Alice" },
      { parentKind: "recommendation", title: "Severance", contactId: null, name: "Alice" },
      { parentKind: "recommendation", title: "Shogun", contactId: null, name: "Alice" },
      { parentKind: "show", title: "The Bear", contactId: null, name: "Alice" },
    ]);
    assert.equal((await inboxOf("bob")).length, 0);
    assert.equal((await accept("bob", bobItem.id)).status, 404);

    const [carolItem] = await inboxOf("carol");
    assert.equal((await accept("carol", carolItem.id)).status, 200);
    // The accept deleted the send, so a decline from a page still listing
    // it finds nothing.
    const lateDecline = await fetchAsProfile(`${baseUrl}/api/share/inbox/${carolItem.id}/decline`, {
      method: "POST",
      headers: asProfile("carol"),
    });
    assert.equal(lateDecline.status, 404);
    assert.equal(
      (
        db.prepare("SELECT COUNT(*) AS count FROM pending_recommendations").get() as {
          count: number;
        }
      ).count,
      0,
    );
    assert.deepEqual(
      recommenderRowsOf("carol").map((row) => [row.title, row.contactId, row.name]),
      [
        ["Andor", "c-alice", "Mom"],
        ["Severance", "c-alice", "Mom"],
        ["Shogun", "c-alice", "Mom"],
        ["The Bear", "c-alice", "Mom"],
      ],
    );
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("sync is refused for a profile the server does not have", async () => {
  const { server, baseUrl } = await startApp([profilesRoutes, syncRoutes]);
  try {
    const now = Date.now();
    const push = () =>
      fetchAsProfile(`${baseUrl}/api/sync/push`, {
        method: "POST",
        headers: { "content-type": "application/json", "x-profile-id": "local-phone" },
        body: JSON.stringify({
          deviceId: "phone-1",
          operations: [
            {
              operationId: "op-1",
              deviceId: "phone-1",
              profileId: "local-phone",
              entityType: "show",
              entityId: "show-1",
              action: "create",
              payload: { id: "show-1", title: "Severance", status: "watching", updatedAt: now },
              createdAt: now,
            },
          ],
        }),
      });

    const refused = await push();
    assert.equal(refused.status, 404);
    assert.equal(((await refused.json()) as { profileNotFound?: boolean }).profileNotFound, true);
    assert.equal(db.prepare("SELECT id FROM shows WHERE id = 'show-1'").get(), undefined);
    const pull = await fetchAsProfile(`${baseUrl}/api/sync/pull`, {
      headers: { "x-profile-id": "local-phone" },
    });
    assert.equal(pull.status, 404);

    // Once the device adds its profile, the same push goes through.
    const created = await fetchAsProfile(`${baseUrl}/api/profiles`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ id: "local-phone", name: "Jamie", ownerKind: "device" }),
    });
    assert.equal(created.status, 200);
    const accepted = await push();
    assert.equal(accepted.status, 200);
    assert.deepEqual(db.prepare("SELECT profileId, title FROM shows WHERE id = 'show-1'").get(), {
      profileId: "local-phone",
      title: "Severance",
    });
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

// The ids go into the path of a request to TMDB with the household's key,
// so `..%2F` once reached other TMDB endpoints.
test("TMDB show and season ids that aren't numbers are refused before TMDB is asked", async () => {
  const { server, baseUrl } = await startApp([tmdbRoutes]);
  const realFetch = globalThis.fetch;
  const previousKey = process.env.TMDB_API_KEY;
  process.env.TMDB_API_KEY = "test-key";
  const tmdbRequests: string[] = [];
  globalThis.fetch = (async (input: string | URL | Request, init?: RequestInit) => {
    const url = String(input instanceof Request ? input.url : input);
    if (!url.startsWith("https://api.themoviedb.org/")) return realFetch(input, init);
    tmdbRequests.push(url);
    return Response.json({ episodes: [], seasons: [] });
  }) as typeof fetch;
  try {
    for (const route of [
      "/api/tmdb/show/..%2F..%2Fconfiguration/season/1",
      "/api/tmdb/show/0/season/1",
      "/api/tmdb/show/7.5/season/1",
      "/api/tmdb/show/7/season/..%2F..%2Fconfiguration",
      "/api/tmdb/show/7/season/-1",
    ]) {
      assert.equal((await fetchAsProfile(`${baseUrl}${route}`)).status, 400, route);
    }
    assert.deepEqual(tmdbRequests, []);
    assert.equal((await fetchAsProfile(`${baseUrl}/api/tmdb/show/7/season/0`)).status, 200);
    assert.equal(tmdbRequests.length, 1);
  } finally {
    globalThis.fetch = realFetch;
    if (previousKey === undefined) delete process.env.TMDB_API_KEY;
    else process.env.TMDB_API_KEY = previousKey;
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("accepting a TV recommendation stores its providers, and a refresh takes TMDB's title", async () => {
  const { server, baseUrl } = await startApp([recommendationsRoutes, showsRoutes]);
  const realFetch = globalThis.fetch;
  const previousKey = process.env.TMDB_API_KEY;
  process.env.TMDB_API_KEY = "test-key";
  let name = "Slow Horses";
  // TMDB answers from here; requests to the test server go through.
  globalThis.fetch = (async (input: string | URL | Request, init?: RequestInit) => {
    const url = String(input instanceof Request ? input.url : input);
    if (!url.startsWith("https://api.themoviedb.org/")) return realFetch(input, init);
    // Providers come appended to the details.
    return Response.json({
      id: 95480,
      name,
      number_of_seasons: 4,
      seasons: [],
      "watch/providers": { results: { US: { flatrate: [{ provider_name: "Apple TV+" }] } } },
    });
  }) as typeof fetch;
  try {
    db.prepare(
      "INSERT INTO recommendations (id, profileId, title, tmdbId, updatedAt) VALUES ('rec-providers', 'pat', 'Slow Horses', 95480, 1000)",
    ).run();
    const accepted = await fetchAsProfile(`${baseUrl}/api/recommendations/rec-providers/accept`, {
      method: "POST",
    });
    assert.equal(accepted.status, 200);
    const { showId } = (await accepted.json()) as { showId: string };
    const stored = () =>
      db.prepare(`${SHOW_SELECT} WHERE shows.id = ?`).get(showId) as {
        title: string;
        tmdbData: string;
        updatedAt: number;
      };
    assert.deepEqual(JSON.parse(stored().tmdbData).watch_providers, {
      flatrate: [{ provider_name: "Apple TV+" }],
    });

    name = "Slow Horses (Renamed)";
    const updatedAt = stored().updatedAt;
    const refreshed = await refreshAgedTitles(baseUrl);
    assert.equal(refreshed.status, 200);
    assert.equal(stored().title, "Slow Horses (Renamed)");
    assert.equal(stored().updatedAt, updatedAt, "cache data must not win last-write-wins");

    // A blank TMDB name keeps the title.
    name = "  ";
    await refreshAgedTitles(baseUrl);
    assert.equal(stored().title, "Slow Horses (Renamed)");
  } finally {
    globalThis.fetch = realFetch;
    if (previousKey === undefined) delete process.env.TMDB_API_KEY;
    else process.env.TMDB_API_KEY = previousKey;
    db.prepare("DELETE FROM shows WHERE tmdbId = 95480").run();
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a refresh records when a movie becomes available on a source, and clears it when it leaves", async () => {
  const { server, baseUrl } = await startApp([showsRoutes]);
  const realFetch = globalThis.fetch;
  const previousKey = process.env.TMDB_API_KEY;
  process.env.TMDB_API_KEY = "test-key";
  let providers: Record<string, unknown> = { flatrate: [{ provider_name: "Netflix" }] };
  globalThis.fetch = (async (input: string | URL | Request, init?: RequestInit) => {
    const url = String(input instanceof Request ? input.url : input);
    if (!url.startsWith("https://api.themoviedb.org/")) return realFetch(input, init);
    const id = Number(new URL(url).pathname.split("/").pop());
    return Response.json({
      id,
      title: `Movie ${id}`,
      "watch/providers": { results: { US: providers } },
    });
  }) as typeof fetch;
  const stored = (id: string) =>
    (
      db.prepare("SELECT availableSince FROM shows WHERE id = ?").get(id) as {
        availableSince: number | null;
      }
    ).availableSince;
  try {
    db.prepare(
      "INSERT INTO sources (id, profileId, name, type) VALUES ('src-avail-netflix', 'pat', 'Netflix', 'streaming')",
    ).run();
    const insertMovie = (id: string, title: string, tmdbId: number, tmdbData: string) =>
      insertShow({ id, profileId: "pat", title, mediaType: "movie", tmdbId, tmdbData });
    insertMovie(
      "movie-arriving",
      "Arriving",
      9101,
      JSON.stringify({ watch_providers: { rent: [{ provider_name: "Apple TV" }] } }),
    );
    insertMovie(
      "movie-already-there",
      "Already There",
      9102,
      JSON.stringify({ watch_providers: { flatrate: [{ provider_name: "Netflix" }] } }),
    );

    const before = Date.now();
    assert.equal((await refreshAgedTitles(baseUrl)).status, 200);
    const since = stored("movie-arriving");
    assert.ok(since != null && since >= before, "a movie that just arrived is marked new");
    assert.equal(stored("movie-already-there"), null, "one already available is not");

    assert.equal((await refreshAgedTitles(baseUrl)).status, 200);
    assert.equal(stored("movie-arriving"), since, "staying available keeps the date");

    providers = { rent: [{ provider_name: "Apple TV" }] };
    assert.equal((await refreshAgedTitles(baseUrl)).status, 200);
    assert.equal(stored("movie-arriving"), null, "leaving available clears it");
  } finally {
    globalThis.fetch = realFetch;
    if (previousKey === undefined) delete process.env.TMDB_API_KEY;
    else process.env.TMDB_API_KEY = previousKey;
    db.prepare("DELETE FROM shows WHERE id IN ('movie-arriving', 'movie-already-there')").run();
    db.prepare("DELETE FROM sources WHERE id = 'src-avail-netflix'").run();
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("recommendation TMDB details are stored and refreshed without touching updatedAt", async () => {
  const { server, baseUrl } = await startApp([recommendationsRoutes, showsRoutes]);
  const realFetch = globalThis.fetch;
  const previousKey = process.env.TMDB_API_KEY;
  process.env.TMDB_API_KEY = "test-key";
  let voteAverage: number | null = 8.7;
  // TMDB answers from here; requests to the test server go through.
  globalThis.fetch = (async (input: string | URL | Request, init?: RequestInit) => {
    const url = String(input instanceof Request ? input.url : input);
    if (!url.startsWith("https://api.themoviedb.org/")) return realFetch(input, init);
    if (voteAverage == null) return new Response("{}", { status: 500 });
    return Response.json({
      id: 95396,
      name: "Severance",
      first_air_date: "2022-02-18",
      number_of_seasons: 2,
      vote_average: voteAverage,
    });
  }) as typeof fetch;
  try {
    db.prepare(
      "INSERT INTO recommendations (id, profileId, title, tmdbId, updatedAt) VALUES ('rec-1', 'pat', 'Severance', 95396, 1000)",
    ).run();
    const stored = () =>
      db.prepare(`${RECOMMENDATION_SELECT} WHERE recommendations.id = 'rec-1'`).get() as {
        tmdbData: string | null;
        updatedAt: number;
      };

    const filled = await fetchAsProfile(`${baseUrl}/api/recommendations/rec-1/details`, {
      method: "POST",
    });
    assert.equal(filled.status, 200);
    assert.equal(
      ((await filled.json()) as { tmdbData: { vote_average: number } }).tmdbData.vote_average,
      8.7,
    );
    assert.equal(stored().updatedAt, 1000, "cache data must not win last-write-wins");

    const list = (await (await fetchAsProfile(`${baseUrl}/api/recommendations`)).json()) as Array<{
      tmdbData: { number_of_seasons: number } | null;
    }>;
    assert.equal(list[0].tmdbData?.number_of_seasons, 2, "served parsed, like show tmdbData");

    voteAverage = 9.1;
    const refreshed = await refreshAgedTitles(baseUrl);
    assert.equal(((await refreshed.json()) as { updatedCount: number }).updatedCount, 1);
    assert.equal(JSON.parse(stored().tmdbData!).vote_average, 9.1);
    assert.equal(stored().updatedAt, 1000);

    // When TMDB can't answer, the stored details stay.
    voteAverage = null;
    const failed = await fetchAsProfile(`${baseUrl}/api/recommendations/rec-1/details`, {
      method: "POST",
    });
    assert.equal(failed.status, 502);
    assert.equal(JSON.parse(stored().tmdbData!).vote_average, 9.1);

    const logged = db.prepare("SELECT COUNT(*) AS count FROM sync_operations").get() as {
      count: number;
    };
    assert.equal(logged.count, 0, "devices get it when they sync titles");
  } finally {
    globalThis.fetch = realFetch;
    if (previousKey === undefined) delete process.env.TMDB_API_KEY;
    else process.env.TMDB_API_KEY = previousKey;
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});
