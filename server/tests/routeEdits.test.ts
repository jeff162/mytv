import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

process.env.AUTHORIZATION_REQUIRED = "false";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-route-edits-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const recommendationsRoutes = (await import("../routes/recommendations")).default;
const contactsRoutes = (await import("../routes/contacts")).default;
const profilesRoutes = (await import("../routes/profiles")).default;
const syncRoutes = (await import("../routes/sync")).default;

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec(
    "DELETE FROM sync_operations; DELETE FROM sync_devices; DELETE FROM recommendations; DELETE FROM contacts; DELETE FROM profiles;",
  );
  delete process.env.MYTV_DEVICE_JOIN_PASSWORD;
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
    "2026-06-21T12:00:00.000Z",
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
              updatedAt: "2026-06-21T13:00:00.000Z",
            },
            createdAt: "2026-06-21T13:00:00.000Z",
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
    "2026-06-21T12:00:00.000Z",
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
              updatedAt: "2026-06-21T13:00:00.000Z",
            },
            createdAt: "2026-06-21T13:00:00.000Z",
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
    "2026-06-21T12:00:00.000Z",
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
              updatedAt: "2026-06-21T13:00:00.000Z",
            },
            createdAt: "2026-06-21T13:00:00.000Z",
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
