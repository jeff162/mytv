import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

// A private profile, kept on a device, can use the household source list:
// its registration carries the choice per device, and it syncs that list and
// nothing else (server/services/privateProfiles.ts, ADR-007).

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-private-household-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const profilesRoutes = (await import("../routes/profiles")).default;
const shareRoutes = (await import("../routes/share")).default;
const syncRoutes = (await import("../routes/sync")).default;
const { resetServerStartForTesting } = await import("../serverStarts");

const HOUSEHOLD = "__household__";

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  const tables = db
    .prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
    .all() as Array<{ name: string }>;
  for (const { name } of tables) db.exec(`DELETE FROM ${name}`);
  resetServerStartForTesting();
  // Pat uses the household list, which has Netflix. Robin's profile is only
  // on the phone.
  db.exec(`
    INSERT INTO profiles (id, name, ownerKind, ownerDeviceId, useHouseholdSources)
      VALUES ('pat', 'Pat', 'device', 'tablet', 1);
    INSERT INTO sources (id, profileId, name, type, isActive, updatedAt)
      VALUES ('h-netflix', '${HOUSEHOLD}', 'Netflix', 'streaming', 1, 1);
  `);
});

type Send = (method: string, url: string, profileId?: string, body?: unknown) => Promise<Response>;

async function withApp(run: (send: Send) => Promise<void>) {
  const app = express();
  app.use(express.json());
  [profilesRoutes, shareRoutes, syncRoutes].forEach((route) => app.use(route));
  const server = await new Promise<import("node:http").Server>((resolve) => {
    const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
  });
  const { port } = server.address() as import("node:net").AddressInfo;
  try {
    await run((method, url, profileId, body) =>
      fetch(`http://127.0.0.1:${port}${url}`, {
        method,
        headers: {
          "content-type": "application/json",
          ...(profileId ? { "x-profile-id": profileId } : {}),
        },
        body: body === undefined ? undefined : JSON.stringify(body),
      }),
    );
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
}

/** Registers Robin's copy on a device, and returns what was granted. */
async function register(send: Send, uses: boolean, deviceId = "phone") {
  const response = await send("PUT", "/api/share/private-profiles/robin", "robin", {
    name: "Robin",
    deviceId,
    useHouseholdSources: uses,
  });
  assert.equal(response.status, 200, await response.clone().text());
  const { useHouseholdSources, householdSourcesInUse } = await response.json();
  return { uses: useHouseholdSources, inUse: householdSourcesInUse };
}

async function patLeaves(send: Send) {
  const response = await send("PUT", "/api/profiles/pat/household-sources", "pat", {
    useHouseholdSources: false,
    householdLeave: "restore",
  });
  assert.equal(response.status, 200);
}

function householdNames(): string[] {
  return (
    db.prepare("SELECT name FROM sources WHERE profileId = ? ORDER BY name").all(HOUSEHOLD) as {
      name: string;
    }[]
  ).map((row) => row.name);
}

function sourceCreate(id: string, name: string, log = HOUSEHOLD) {
  return {
    operationId: `op-${id}`,
    deviceId: "phone",
    profileId: log,
    entityType: "source",
    entityId: id,
    action: "create",
    payload: { id, name, type: "streaming", isActive: true, updatedAt: 5000 },
    createdAt: 5000,
  };
}

test("a registered private profile that uses the household list syncs it, and never its own log", async () => {
  await withApp(async (send) => {
    assert.deepEqual(await register(send, true), { uses: true, inUse: true });

    const snapshot = await send(
      "GET",
      "/api/sync/snapshot?scope=household&deviceId=phone",
      "robin",
    );
    assert.equal(snapshot.status, 200);
    assert.deepEqual(
      (await snapshot.json()).sources.map((source: { name: string }) => source.name),
      ["Netflix"],
    );
    const pushed = await send("POST", "/api/sync/push?scope=household", "robin", {
      deviceId: "phone",
      cursor: 0,
      operations: [sourceCreate("h-max", "Max")],
    });
    assert.equal((await pushed.json()).applied, 1);
    assert.deepEqual(householdNames(), ["Max", "Netflix"]);
    for (const [method, url, body] of [
      ["GET", "/api/sync/generations?scope=household&deviceId=phone", undefined],
      ["GET", "/api/sync/pull?scope=household&deviceId=phone", undefined],
      ["POST", "/api/sync/devices?scope=household", { deviceId: "phone" }],
      ["PATCH", "/api/sync/devices/phone/cursor?scope=household", { cursor: 1 }],
    ] as const) {
      assert.equal((await send(method, url, "robin", body)).status, 200, url);
    }

    // Its own log, and the household list of a copy that doesn't use it.
    for (const [method, url, body] of [
      ["GET", "/api/sync/generations?deviceId=phone", undefined],
      ["GET", "/api/sync/snapshot?deviceId=phone", undefined],
      ["GET", "/api/sync/pull?deviceId=phone", undefined],
      [
        "POST",
        "/api/sync/push",
        { deviceId: "phone", operations: [sourceCreate("x", "X", "robin")] },
      ],
      ["GET", "/api/sync/titles", undefined],
    ] as const) {
      assert.equal((await send(method, url, "robin", body)).status, 404, url);
    }
    for (const url of ["generations", "snapshot", "pull"]) {
      const refused = await send(
        "GET",
        `/api/sync/${url}?scope=household&deviceId=laptop`,
        "robin",
      );
      assert.equal(refused.status, 409, url);
      assert.equal((await refused.json()).householdSourcesNotUsed, true);
    }
    const refusedPush = await send("POST", "/api/sync/push?scope=household", "robin", {
      deviceId: "laptop",
      operations: [sourceCreate("h-hulu", "Hulu")],
    });
    assert.equal((await refusedPush.json()).skipped, 1);
    assert.deepEqual(householdNames(), ["Max", "Netflix"]);
    assert.equal(
      (await send("GET", "/api/sync/pull?scope=household&deviceId=phone", "stranger")).status,
      404,
    );
  });
});

test("a private profile keeps the household list in use until its last copy stops", async () => {
  await withApp(async (send) => {
    await register(send, true);
    // Another copy under the same id that doesn't use the list takes
    // nothing from this one.
    assert.deepEqual(await register(send, false, "laptop"), { uses: false, inUse: true });
    await patLeaves(send);
    assert.deepEqual(householdNames(), ["Netflix"]);
    assert.deepEqual(await register(send, true), { uses: true, inUse: false });

    // A new profile starts on the list, as while a server profile uses it.
    const created = await (await send("POST", "/api/profiles", undefined, { name: "Jo" })).json();
    assert.equal(created.useHouseholdSources, 1);
    db.prepare("DELETE FROM profiles WHERE id = ?").run(created.id);

    assert.deepEqual(await register(send, false), { uses: false, inUse: false });
    assert.deepEqual(householdNames(), []);
  });
});

test("a private profile can't use a list that is gone, or start one", async () => {
  await withApp(async (send) => {
    await patLeaves(send);
    assert.deepEqual(await register(send, true), { uses: false, inUse: false });
    assert.equal(
      (await send("GET", "/api/sync/snapshot?scope=household&deviceId=phone", "robin")).status,
      409,
    );
  });
});

test("a server profile joining a list only a private profile uses doesn't replace it", async () => {
  await withApp(async (send) => {
    await register(send, true);
    await patLeaves(send);
    db.exec(`
      INSERT INTO sources (id, profileId, name, type, isActive, updatedAt)
        VALUES ('p-hulu', 'pat', 'Hulu', 'streaming', 1, 1);
    `);
    const joined = await send("PUT", "/api/profiles/pat/household-sources", "pat", {
      useHouseholdSources: true,
    });
    assert.equal(joined.status, 200);
    assert.deepEqual(householdNames(), ["Netflix"]);
  });
});

test("removing a registration drops the list with its last user", async () => {
  await withApp(async (send) => {
    await register(send, true);
    await register(send, true, "laptop");
    await patLeaves(send);

    // The phone deletes its copy; the laptop's still uses the list.
    const remove = (query = "") =>
      send("DELETE", `/api/share/private-profiles/robin${query}`, "pat");
    assert.equal((await remove("?deviceId=phone")).status, 200);
    assert.deepEqual(householdNames(), ["Netflix"]);
    const recipients = await (await send("GET", "/api/share/recipients", "pat")).json();
    assert.deepEqual(
      recipients.map((r: { id: string; useHouseholdSources: boolean }) => [
        r.id,
        r.useHouseholdSources,
      ]),
      [["robin", true]],
    );

    // The web's Remove takes the registration whole.
    assert.equal((await remove()).status, 200);
    assert.deepEqual(householdNames(), []);
    assert.equal(
      (db.prepare("SELECT COUNT(*) AS n FROM private_household_users").get() as { n: number }).n,
      0,
    );
  });
});

test("taking the list's last user local, and back, keeps the list and its use", async () => {
  await withApp(async (send) => {
    const taken = await send("POST", "/api/sync/take-local", "pat", { deviceId: "tablet" });
    assert.equal(taken.status, 200, await taken.clone().text());
    assert.deepEqual(householdNames(), ["Netflix"]);
    assert.equal(
      (await send("GET", "/api/sync/snapshot?scope=household&deviceId=tablet", "pat")).status,
      200,
    );

    const add = (profile: Record<string, unknown>) =>
      send("POST", "/api/sync/profiles", profile.id as string, {
        deviceId: "tablet",
        profile: { name: "Pat", ownerKind: "device", ownerDeviceId: "tablet", ...profile },
        operations: [],
      });
    const added = await add({ id: "pat", useHouseholdSources: true, householdJoinedAt: 4000 });
    assert.equal(added.status, 200, await added.clone().text());
    const { profile } = await added.json();
    assert.equal(profile.useHouseholdSources, 1);
    assert.equal(profile.householdJoinedAt, 4000);
    assert.deepEqual(householdNames(), ["Netflix"]);
    assert.equal(db.prepare("SELECT 1 FROM private_household_users").get(), undefined);

    // With the list gone, nothing is added, so the device can ask first.
    await patLeaves(send);
    const refused = await add({ id: "robin", useHouseholdSources: true });
    assert.equal(refused.status, 409);
    assert.equal((await refused.json()).householdSourcesGone, true);
    assert.equal(db.prepare("SELECT 1 FROM profiles WHERE id = 'robin'").get(), undefined);
  });
});

test("a device with only a private profile notices a database put back from an older copy", async () => {
  await withApp(async (send) => {
    await register(send, true);
    const checkIn = async (known: Record<string, string>) => {
      const query = new URLSearchParams({ scope: "household", deviceId: "phone", ...known });
      const response = await send("GET", `/api/sync/generations?${query}`, "robin");
      assert.equal(response.status, 200);
      return response.json();
    };
    const { generations, serverStart } = await checkIn({});
    const same = await checkIn({
      generation: String(generations.householdSources),
      cursor: "0",
      startNumber: String(serverStart.number),
      startId: serverStart.id,
    });
    assert.deepEqual(same.generations, generations);

    // The cursor is past the end of the household log.
    const lost = await checkIn({
      generation: String(generations.householdSources),
      cursor: "50",
    });
    assert.equal(lost.generations.householdSources, generations.householdSources + 1);
    // Its other devices are told of their own data too.
    const pat = await (await send("GET", "/api/sync/generations?deviceId=tablet", "pat")).json();
    assert.equal(pat.generations.profile, 1);
  });
});
