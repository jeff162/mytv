import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";


const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-route-edits-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const recommendationsRoutes = (await import("../routes/recommendations")).default;
const contactsRoutes = (await import("../routes/contacts")).default;
const profilesRoutes = (await import("../routes/profiles")).default;
const showsRoutes = (await import("../routes/shows")).default;
const syncRoutes = (await import("../routes/sync")).default;
const shareRoutes = (await import("../routes/share")).default;
const { decryptBundle, parseEnvelope } = await import("../services/share");

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec(
    "DELETE FROM sync_operations; DELETE FROM sync_devices; DELETE FROM shows; DELETE FROM recommendations; DELETE FROM contacts; DELETE FROM profiles;",
  );
  // Requests without x-profile-id act as the first profile, or as
  // `primary-user` when there is none. Sync refuses unknown profiles, so
  // that fallback profile has to exist.
  db.prepare("INSERT INTO profiles (id, name, shareSecret) VALUES ('primary-user', 'Primary', 'PRIMARY1')").run();
  delete process.env.MYTV_DEVICE_JOIN_PASSWORD;
  delete process.env.MYTV_SYNC_DEVICE_ACTIVE_DAYS;
});

test("web show updates are recorded for device sync pulls", async () => {
  const { server, baseUrl } = await startApp([showsRoutes, syncRoutes]);
  try {
    const createResponse = await fetch(`${baseUrl}/api/shows`, {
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

    const patchResponse = await fetch(`${baseUrl}/api/shows/${created.id}`, {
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
    assert.deepEqual(payload.tmdbData, { id: 108545, name: "3 Body Problem" });

    const pullResponse = await fetch(`${baseUrl}/api/sync/pull?deviceId=phone-1&since=0`);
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

test("profiles allow duplicate display names and preserve origin metadata", async () => {
  const { server, baseUrl } = await startApp([profilesRoutes]);
  try {
    const firstResponse = await fetch(`${baseUrl}/api/profiles`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ name: "Jamie" }),
    });
    assert.equal(firstResponse.status, 200);

    const secondResponse = await fetch(`${baseUrl}/api/profiles`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        name: "Jamie",
        originKind: "device",
        originDeviceId: "device-1",
        originDeviceName: "Kitchen tablet",
      }),
    });
    assert.equal(secondResponse.status, 200);
    const created = (await secondResponse.json()) as Record<string, unknown>;
    assert.equal(created.name, "Jamie");
    assert.equal(created.originKind, "device");
    assert.equal(created.originDeviceId, "device-1");
    assert.equal(created.originDeviceName, "Kitchen tablet");

    const rows = db.prepare("SELECT * FROM profiles WHERE name = ?").all("Jamie") as Array<
      Record<string, unknown>
    >;
    assert.equal(rows.length, 2);
    assert.deepEqual(new Set(rows.map((row) => row.originKind)), new Set(["server", "device"]));
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("device-origin profile creation requires join password when configured", async () => {
  process.env.MYTV_DEVICE_JOIN_PASSWORD = "household-secret";
  const { server, baseUrl } = await startApp([profilesRoutes]);
  try {
    const rejectedResponse = await fetch(`${baseUrl}/api/profiles`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        name: "Tablet profile",
        originKind: "device",
        originDeviceId: "device-1",
      }),
    });
    assert.equal(rejectedResponse.status, 403);

    const webProfileResponse = await fetch(`${baseUrl}/api/profiles`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ name: "Web profile" }),
    });
    assert.equal(webProfileResponse.status, 200);

    const acceptedResponse = await fetch(`${baseUrl}/api/profiles`, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-device-join-password": "household-secret",
      },
      body: JSON.stringify({
        name: "Tablet profile",
        originKind: "device",
        originDeviceId: "device-1",
      }),
    });
    assert.equal(acceptedResponse.status, 200);
  } finally {
    delete process.env.MYTV_DEVICE_JOIN_PASSWORD;
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("new sync devices require join password when configured", async () => {
  process.env.MYTV_DEVICE_JOIN_PASSWORD = "household-secret";
  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const rejectedResponse = await fetch(`${baseUrl}/api/sync/devices`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ deviceId: "phone-1", name: "Phone" }),
    });
    assert.equal(rejectedResponse.status, 403);

    const acceptedResponse = await fetch(`${baseUrl}/api/sync/devices`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        deviceId: "phone-1",
        name: "Phone",
        deviceJoinPassword: "household-secret",
      }),
    });
    assert.equal(acceptedResponse.status, 200);

    const existingDeviceResponse = await fetch(`${baseUrl}/api/sync/devices`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ deviceId: "phone-1", name: "Renamed phone" }),
    });
    assert.equal(existingDeviceResponse.status, 200);
  } finally {
    delete process.env.MYTV_DEVICE_JOIN_PASSWORD;
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("sync pull completes when only same-device operations remain", async () => {
  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const pushResponse = await fetch(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        deviceId: "phone-1",
        operations: [
          {
            operationId: "op-phone-1-only",
            deviceId: "phone-1",
            profileId: "primary-user",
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

    const pullResponse = await fetch(`${baseUrl}/api/sync/pull?deviceId=phone-1&since=0`);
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

    const ackResponse = await fetch(`${baseUrl}/api/sync/devices/phone-1/cursor`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ cursor: pushBody.cursor }),
    });
    assert.equal(ackResponse.status, 200);
    const afterAckDevice = db
      .prepare("SELECT lastPulledSequence FROM sync_devices WHERE deviceId = ?")
      .get("phone-1") as { lastPulledSequence: number };
    assert.equal(afterAckDevice.lastPulledSequence, pushBody.cursor);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("sync pull marks stale cursors when retained history starts later", async () => {
  const insertedAt = 1782046800000;
  const insertOperation = db.prepare(
    `
    INSERT INTO sync_operations (
      operationId,
      accountId,
      profileId,
      deviceId,
      entityType,
      entityId,
      action,
      payload,
      createdAt,
      appliedAt
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `,
  );

  insertOperation.run(
    "op-retained-old",
    "local",
    "primary-user",
    "__server__",
    "show",
    "show-retained-old",
    "update",
    JSON.stringify({ id: "show-retained-old", title: "Purged" }),
    insertedAt,
    insertedAt,
  );
  insertOperation.run(
    "op-retained-current",
    "local",
    "primary-user",
    "__server__",
    "show",
    "show-retained-current",
    "update",
    JSON.stringify({ id: "show-retained-current", title: "Retained" }),
    insertedAt,
    insertedAt,
  );
  db.prepare("DELETE FROM sync_operations WHERE operationId = ?").run("op-retained-old");

  const retained = db
    .prepare("SELECT MIN(sequence) AS sequence FROM sync_operations")
    .get() as { sequence: number };

  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const pullResponse = await fetch(`${baseUrl}/api/sync/pull?deviceId=phone-2&since=0`);
    assert.equal(pullResponse.status, 200);
    const pullBody = (await pullResponse.json()) as {
      firstRetainedSequence: number;
      snapshotRequired: boolean;
      operations: Array<{ operationId: string }>;
    };
    assert.equal(pullBody.firstRetainedSequence, retained.sequence);
    assert.equal(pullBody.snapshotRequired, true);
    assert.deepEqual(
      pullBody.operations.map((operation) => operation.operationId),
      ["op-retained-current"],
    );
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
    const ackResponse = await fetch(`${baseUrl}/api/sync/devices/phone-1/cursor`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ cursor: 2 }),
    });
    assert.equal(ackResponse.status, 200);
    const ackBody = (await ackResponse.json()) as { purgedOperations: number };
    assert.equal(ackBody.purgedOperations, 0);

    const retained = db
      .prepare("SELECT COUNT(*) AS count FROM sync_operations")
      .get() as { count: number };
    assert.equal(retained.count, 2);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("inactive devices are ignored for purge and require snapshot on return", async () => {
  process.env.MYTV_SYNC_DEVICE_ACTIVE_DAYS = "30";
  seedSyncOperation("op-purge-1", "show-purge-1");
  seedSyncOperation("op-purge-2", "show-purge-2");
  const latest = db
    .prepare("SELECT MAX(sequence) AS sequence FROM sync_operations")
    .get() as { sequence: number };
  seedSyncDevice("phone-current", 0);
  seedSyncDevice("phone-old", 0, THIRTY_ONE_DAYS_MS);

  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const ackResponse = await fetch(`${baseUrl}/api/sync/devices/phone-current/cursor`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ cursor: latest.sequence }),
    });
    assert.equal(ackResponse.status, 200);
    const ackBody = (await ackResponse.json()) as { purgedOperations: number };
    assert.equal(ackBody.purgedOperations, 2);

    const retained = db
      .prepare("SELECT COUNT(*) AS count FROM sync_operations")
      .get() as { count: number };
    assert.equal(retained.count, 0);

    db.prepare("UPDATE sync_devices SET lastSeenAt = ? WHERE deviceId = ?").run(
      Date.now() - THIRTY_ONE_DAYS_MS,
      "phone-old",
    );
    const pullResponse = await fetch(`${baseUrl}/api/sync/pull?deviceId=phone-old&since=0`);
    assert.equal(pullResponse.status, 200);
    const pullBody = (await pullResponse.json()) as {
      snapshotRequired: boolean;
      deviceInactive: boolean;
    };
    assert.equal(pullBody.snapshotRequired, true);
    assert.equal(pullBody.deviceInactive, true);
  } finally {
    delete process.env.MYTV_SYNC_DEVICE_ACTIVE_DAYS;
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("inactive device pushes are rejected without applying operations", async () => {
  process.env.MYTV_SYNC_DEVICE_ACTIVE_DAYS = "30";
  seedSyncDevice("phone-old", 0, THIRTY_ONE_DAYS_MS);

  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const pushResponse = await fetch(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        deviceId: "phone-old",
        operations: [
          {
            operationId: "op-inactive-create",
            deviceId: "phone-old",
            profileId: "primary-user",
            entityType: "show",
            entityId: "show-inactive-create",
            action: "create",
            payload: {
              id: "show-inactive-create",
              title: "Inactive stale show",
              updatedAt: 1782046800000,
            },
            createdAt: 1782046800000,
          },
        ],
      }),
    });
    assert.equal(pushResponse.status, 200);
    const pushBody = (await pushResponse.json()) as {
      accepted: number;
      applied: number;
      skipped: number;
      deviceInactive: boolean;
      snapshotRequired: boolean;
      errors: Array<{ operationId: string; error: string }>;
    };
    assert.equal(pushBody.accepted, 0);
    assert.equal(pushBody.applied, 0);
    assert.equal(pushBody.skipped, 1);
    assert.equal(pushBody.deviceInactive, true);
    assert.equal(pushBody.snapshotRequired, true);
    assert.deepEqual(pushBody.errors, [
      {
        operationId: "op-inactive-create",
        error: "device inactive; snapshot required",
      },
    ]);

    const show = db.prepare("SELECT id FROM shows WHERE id = ?").get("show-inactive-create");
    assert.equal(show, undefined);
    const operation = db
      .prepare("SELECT operationId FROM sync_operations WHERE operationId = ?")
      .get("op-inactive-create");
    assert.equal(operation, undefined);
  } finally {
    delete process.env.MYTV_SYNC_DEVICE_ACTIVE_DAYS;
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("stale source availability sync operations are not broadcast", async () => {
  db.prepare(
    `
    INSERT INTO sources (
      id, userId, profileId, name, type, isActive, availabilityVersion, updatedAt
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    "source-stale-broadcast",
    "local",
    "__household__",
    "Shared source",
    "streaming",
    1,
    3,
    1782043200000,
  );

  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const pushResponse = await fetch(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        deviceId: "phone-1",
        operations: [
          {
            operationId: "op-stale-source-availability",
            deviceId: "phone-1",
            profileId: "primary-user",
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
    assert.equal(pushBody.accepted, 1);
    assert.equal(pushBody.skipped, 1);
    assert.deepEqual(pushBody.errors, [
      {
        operationId: "op-stale-source-availability",
        error: "stale source availability version",
      },
    ]);

    const pullResponse = await fetch(`${baseUrl}/api/sync/pull?deviceId=phone-2&since=0`);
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
      id, userId, profileId, name, type, relationshipVersion, updatedAt
    )
    VALUES (?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    "source-invalid-broadcast",
    "local",
    "__household__",
    "Invalid relationship source",
    "streaming",
    1,
    1782043200000,
  );

  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const pushResponse = await fetch(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        deviceId: "phone-1",
        operations: [
          {
            operationId: "op-invalid-source-relationship",
            deviceId: "phone-1",
            profileId: "primary-user",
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

    const pullResponse = await fetch(`${baseUrl}/api/sync/pull?deviceId=phone-2&since=0`);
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
      id, userId, profileId, name, type, updatedAt
    )
    VALUES (?, ?, ?, ?, ?, ?)
  `,
  ).run(
    "source-duplicate-existing",
    "local",
    "__household__",
    "Netflix",
    "streaming",
    1782043200000,
  );

  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const pushResponse = await fetch(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        deviceId: "phone-1",
        operations: [
          {
            operationId: "op-duplicate-source-name",
            deviceId: "phone-1",
            profileId: "primary-user",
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

    const pullResponse = await fetch(`${baseUrl}/api/sync/pull?deviceId=phone-2&since=0`);
    assert.equal(pullResponse.status, 200);
    const pullBody = (await pullResponse.json()) as { operations: unknown[] };
    assert.deepEqual(pullBody.operations, []);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("recommendation patch preserves omitted fields and updates selected ones", async () => {
  const { server, baseUrl } = await startApp([recommendationsRoutes]);
  try {
    const createResponse = await fetch(`${baseUrl}/api/recommendations`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        title: "Original title",
        recommender: "Original recommender",
        notes: "Original notes",
        service: "Original service",
        tmdbId: 101,
        posterUrl: "/poster-old.jpg",
      }),
    });
    assert.equal(createResponse.status, 200);
    const created = (await createResponse.json()) as { id: string };

    const patchResponse = await fetch(`${baseUrl}/api/recommendations/${created.id}`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        recommender: "Updated recommender",
        notes: null,
      }),
    });
    assert.equal(patchResponse.status, 200);

    const row = db.prepare("SELECT * FROM recommendations WHERE id = ?").get(created.id) as
      | Record<string, unknown>
      | undefined;
    assert.ok(row);
    assert.equal(row?.title, "Original title");
    assert.equal(row?.recommender, "Updated recommender");
    assert.equal(row?.notes, null);
    assert.equal(row?.service, "Original service");
    assert.equal(row?.tmdbId, 101);
    assert.equal(row?.posterUrl, "/poster-old.jpg");
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("contact creation requires a name", async () => {
  const { server, baseUrl } = await startApp([contactsRoutes]);
  try {
    for (const body of [{ friendProfileId: "friend-1" }, { name: "   ", friendProfileId: "friend-1" }]) {
      const response = await fetch(`${baseUrl}/api/contacts`, {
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

test("contact patch preserves omitted fields and clears explicit nulls", async () => {
  const { server, baseUrl } = await startApp([contactsRoutes]);
  try {
    const createResponse = await fetch(`${baseUrl}/api/contacts`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        name: "Original contact",
        friendProfileId: "friend-original",
        secret: "secret-original",
      }),
    });
    assert.equal(createResponse.status, 200);
    const created = (await createResponse.json()) as { id: string };

    const patchResponse = await fetch(`${baseUrl}/api/contacts/${created.id}`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        name: "Updated contact",
        friendProfileId: null,
      }),
    });
    assert.equal(patchResponse.status, 200);

    const row = db.prepare("SELECT * FROM contacts WHERE id = ?").get(created.id) as
      | Record<string, unknown>
      | undefined;
    assert.ok(row);
    assert.equal(row?.name, "Updated contact");
    assert.equal(row?.friendProfileId, null);
    assert.equal(row?.secret, "secret-original");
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
      accountId,
      profileId,
      deviceId,
      entityType,
      entityId,
      action,
      payload,
      createdAt,
      appliedAt
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    operationId,
    "local",
    "primary-user",
    "__server__",
    "show",
    entityId,
    "update",
    JSON.stringify({ id: entityId, title: entityId }),
    timestamp,
    timestamp,
  );
}

const THIRTY_ONE_DAYS_MS = 31 * 24 * 60 * 60 * 1000;

function seedSyncDevice(deviceId: string, lastPulledSequence: number, lastSeenAgoMs = 0) {
  const now = Date.now();
  db.prepare(
    `
    INSERT INTO sync_devices (
      deviceId,
      accountId,
      profileId,
      name,
      lastPulledSequence,
      createdAt,
      updatedAt,
      lastSeenAt
    )
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
  `,
  ).run(
    deviceId,
    "local",
    "primary-user",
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
      profileId: "primary-user",
      entityType: "show",
      entityId: `show-${operationId}`,
      action: "create",
      payload: { id: `show-${operationId}`, title: "Old app show", updatedAt: 1782046800000 },
      createdAt: 1782046800000,
      ...overrides,
    });
    const pushResponse = await fetch(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        deviceId: "phone-1",
        operations: [
          // An app older than schema 20 sends ISO text.
          operation("iso-created", { createdAt: "2026-06-21T13:00:00.000Z" }),
          operation("iso-payload", {
            payload: { id: "show-iso-payload", title: "Old app show", lastWatchedAt: "2026-06-21T13:00:00.000Z" },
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
    const createResponse = await fetch(`${baseUrl}/api/shows`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ title: "Severance", currentSeason: 1, currentEpisode: 1, status: "watching" }),
    });
    const { id } = (await createResponse.json()) as { id: string };

    const response = await fetch(`${baseUrl}/api/shows/${id}`, {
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
    fetch(`${baseUrl}/api/shows/${id}`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(body),
    });
  const progress = (id: string) =>
    db.prepare("SELECT currentEpisode, progressVersion FROM shows WHERE id = ?").get(id);
  try {
    const createResponse = await fetch(`${baseUrl}/api/shows`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ title: "Below Deck", currentSeason: 13, currentEpisode: 0, status: "watching" }),
    });
    const { id } = (await createResponse.json()) as { id: string };
    // Another device marks episode 1 watched; the page still shows version 1.
    assert.equal((await patch(id, { currentEpisode: 1, baseVersions: { progress: 1 } })).status, 200);
    assert.deepEqual(progress(id), { currentEpisode: 1, progressVersion: 2 });

    // The page, still on version 1, marks episode 1 again: not ahead, so rejected,
    // and the reply carries the server copy.
    const stale = await patch(id, { currentEpisode: 1, baseVersions: { progress: 1 } });
    assert.equal(stale.status, 409);
    const body = (await stale.json()) as { error: string; show: { currentEpisode: number } };
    assert.equal(body.error, "stale show progress version");
    assert.equal(body.show.currentEpisode, 1);

    // A stale edit that moves backwards is rejected too.
    assert.equal((await patch(id, { currentEpisode: 0, baseVersions: { progress: 1 } })).status, 409);
    assert.deepEqual(progress(id), { currentEpisode: 1, progressVersion: 2 });

    // A stale edit that moves farther ahead still wins.
    assert.equal((await patch(id, { currentEpisode: 3, baseVersions: { progress: 1 } })).status, 200);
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

test("a profile's share secret is served only to that profile", async () => {
  // Alice must be the server's first profile for the headerless check below.
  db.prepare("DELETE FROM profiles").run();
  const { server, baseUrl } = await startApp([profilesRoutes]);
  try {
    const createResponse = await fetch(`${baseUrl}/api/profiles`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ name: "Alice" }),
    });
    const created = (await createResponse.json()) as Record<string, unknown>;
    assert.equal("shareSecret" in created, false);
    const aliceId = created.id as string;

    const listResponse = await fetch(`${baseUrl}/api/profiles`);
    const listed = (await listResponse.json()) as Array<Record<string, unknown>>;
    assert.equal(listed.length, 1);
    assert.equal("shareSecret" in listed[0], false);

    const secretUrl = `${baseUrl}/api/profiles/${aliceId}/share-secret`;
    const ownResponse = await fetch(secretUrl, { headers: { "x-profile-id": aliceId } });
    assert.equal(ownResponse.status, 200);
    const { shareSecret } = (await ownResponse.json()) as { shareSecret: string };
    assert.match(shareSecret, /^[A-Z0-9]{8}$/);

    const otherResponse = await fetch(secretUrl, { headers: { "x-profile-id": "someone-else" } });
    assert.equal(otherResponse.status, 403);
    // Without the header the server acts as its first profile, Alice, so a
    // missing header must be refused rather than trusted.
    const headerlessResponse = await fetch(secretUrl);
    assert.equal(headerlessResponse.status, 403);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("a profile created on a device keeps the share secret it brings", async () => {
  const { server, baseUrl } = await startApp([profilesRoutes]);
  try {
    const create = (body: Record<string, unknown>) =>
      fetch(`${baseUrl}/api/profiles`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ name: "Jamie", originKind: "device", ...body }),
      });

    const created = await create({ id: "local-1", shareSecret: "PHONE123" });
    assert.equal(created.status, 200);
    const secretResponse = await fetch(`${baseUrl}/api/profiles/local-1/share-secret`, {
      headers: { "x-profile-id": "local-1" },
    });
    assert.deepEqual(await secretResponse.json(), { shareSecret: "PHONE123" });

    const refused = await create({ id: "local-2", shareSecret: "too short" });
    assert.equal(refused.status, 400);
    assert.equal(db.prepare("SELECT id FROM profiles WHERE id = 'local-2'").get(), undefined);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});

test("share codes are encrypted with the sender's stored secret", async () => {
  const { server, baseUrl } = await startApp([profilesRoutes, contactsRoutes, shareRoutes]);
  try {
    const createProfile = async (name: string) => {
      const response = await fetch(`${baseUrl}/api/profiles`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ name }),
      });
      return ((await response.json()) as { id: string }).id;
    };
    const aliceId = await createProfile("Alice");
    const bobId = await createProfile("Bob");
    const carolId = await createProfile("Carol");
    const secretResponse = await fetch(`${baseUrl}/api/profiles/${aliceId}/share-secret`, {
      headers: { "x-profile-id": aliceId },
    });
    const { shareSecret } = (await secretResponse.json()) as { shareSecret: string };

    db.prepare("INSERT INTO shows (id, userId, profileId, title, tmdbId) VALUES ('show-1', 'local', ?, 'Severance', 95396)")
      .run(aliceId);

    // Bob has Alice's invite; Carol holds a secret that is not Alice's.
    const addContact = (profileId: string, secret: string) =>
      fetch(`${baseUrl}/api/contacts`, {
        method: "POST",
        headers: { "content-type": "application/json", "x-profile-id": profileId },
        body: JSON.stringify({ name: "Alice", friendProfileId: aliceId, secret }),
      });
    assert.equal((await addContact(bobId, shareSecret)).status, 200);
    assert.equal((await addContact(carolId, "WRONGKEY")).status, 200);

    // The client sends no secret: the server uses Alice's stored one.
    const bundleResponse = await fetch(`${baseUrl}/api/share/bundle`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-profile-id": aliceId },
      body: JSON.stringify({ showIds: ["show-1"] }),
    });
    assert.equal(bundleResponse.status, 200);
    const { payload, bundle } = (await bundleResponse.json()) as { payload: string; bundle: unknown };

    // The readable bundle the client previews is exactly what the code holds.
    const envelope = parseEnvelope(payload);
    assert.ok(envelope);
    const decrypted = decryptBundle(envelope, [shareSecret]);
    assert.ok("bundle" in decrypted);
    assert.deepEqual(bundle, decrypted.bundle);
    assert.equal(decrypted.bundle.shows[0].title, "Severance");

    const importAs = (profileId: string) =>
      fetch(`${baseUrl}/api/share/import`, {
        method: "POST",
        headers: { "content-type": "application/json", "x-profile-id": profileId },
        body: JSON.stringify({ payload, dryRun: false }),
      });
    const bobImport = await importAs(bobId);
    assert.equal(bobImport.status, 200);
    assert.equal(((await bobImport.json()) as { count: number }).count, 1);
    assert.equal((await importAs(carolId)).status, 401);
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
      fetch(`${baseUrl}/api/sync/push`, {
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
    const pull = await fetch(`${baseUrl}/api/sync/pull`, { headers: { "x-profile-id": "local-phone" } });
    assert.equal(pull.status, 404);

    // Once the device adds its profile, the same push goes through.
    const created = await fetch(`${baseUrl}/api/profiles`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ id: "local-phone", name: "Jamie", originKind: "device" }),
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
