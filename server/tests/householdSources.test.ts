import assert from "node:assert/strict";
import Database from "better-sqlite3";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

// Household Sources is each profile's choice (server/services/householdSources.ts,
// ADR-007).

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-household-sources-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const profilesRoutes = (await import("../routes/profiles")).default;
const sourcesRoutes = (await import("../routes/sources")).default;
const syncRoutes = (await import("../routes/sync")).default;
const dataIORoutes = (await import("../routes/dataIO")).default;
const { computeIntegrityHash } = await import("../integrityHash");
const { applyMigrations } = await import("../../database-migrations");
const { baselineDatabase } = await import("./baselineSchema");

const HOUSEHOLD = "__household__";

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec(
    "DELETE FROM profiles; DELETE FROM sources; DELETE FROM sync_operations; DELETE FROM sync_devices; DELETE FROM sync_tombstones; DELETE FROM sync_field_edits; DELETE FROM sync_generations;",
  );
});

interface SourceSeed {
  name: string;
  alias?: string;
  providedBy?: string;
}

/** Seeds a list; links name another source of the same list. */
function seedSources(scopeId: string, seeds: SourceSeed[]) {
  const id = (name: string) => `${scopeId}-${name}`;
  for (const seed of seeds) {
    db.prepare(
      "INSERT INTO sources (id, profileId, name, type, isActive, aliasForSourceId, providedBySourceId, updatedAt) VALUES (?, ?, ?, 'streaming', 1, ?, ?, 1000)",
    ).run(
      id(seed.name),
      scopeId,
      seed.name,
      seed.alias ? id(seed.alias) : null,
      seed.providedBy ? id(seed.providedBy) : null,
    );
  }
}

/** A list by name, each with the names it links to. */
function list(
  scopeId: string,
): Record<string, { alias: string | null; providedBy: string | null }> {
  const rows = db
    .prepare(
      `SELECT s.id, s.name, a.name AS alias, p.name AS providedBy,
              a.profileId AS aliasScope, p.profileId AS providerScope
       FROM sources s
       LEFT JOIN sources a ON a.id = s.aliasForSourceId
       LEFT JOIN sources p ON p.id = s.providedBySourceId
       WHERE s.profileId = ? ORDER BY s.name`,
    )
    .all(scopeId) as Array<{
    name: string;
    alias: string | null;
    providedBy: string | null;
    aliasScope: string | null;
    providerScope: string | null;
  }>;
  for (const row of rows) {
    // A link never leaves its list.
    if (row.aliasScope) assert.equal(row.aliasScope, scopeId);
    if (row.providerScope) assert.equal(row.providerScope, scopeId);
  }
  return Object.fromEntries(
    rows.map((row) => [row.name, { alias: row.alias, providedBy: row.providedBy }]),
  );
}

function sourceIds(scopeId: string): string[] {
  return (
    db.prepare("SELECT id FROM sources WHERE profileId = ?").all(scopeId) as Array<{ id: string }>
  ).map((row) => row.id);
}

function count(sql: string, ...params: unknown[]): number {
  return (db.prepare(sql).get(...params) as { n: number }).n;
}

function householdGeneration(): number {
  const row = db
    .prepare("SELECT generation FROM sync_generations WHERE scopeId = ?")
    .get(HOUSEHOLD) as { generation: number } | undefined;
  return row?.generation ?? 0;
}

function setting(profileId: string) {
  return db
    .prepare(
      "SELECT useHouseholdSources, householdJoinedAt, searchForMatches FROM profiles WHERE id = ?",
    )
    .get(profileId) as {
    useHouseholdSources: number;
    householdJoinedAt: number | null;
    searchForMatches: number;
  };
}

async function withApp(run: (api: Api) => Promise<void>) {
  const app = express();
  app.use(express.json());
  [profilesRoutes, sourcesRoutes, syncRoutes, dataIORoutes].forEach((route) => app.use(route));
  const server = await new Promise<import("node:http").Server>((resolve) => {
    const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
  });
  const address = server.address();
  if (!address || typeof address === "string") throw new Error("Expected a server address");
  try {
    await run(new Api(`http://127.0.0.1:${address.port}`));
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
}

class Api {
  constructor(readonly baseUrl: string) {}

  async send(method: string, url: string, profileId: string | null, body?: unknown) {
    const headers: Record<string, string> = { "content-type": "application/json" };
    if (profileId) headers["x-profile-id"] = profileId;
    return fetch(`${this.baseUrl}${url}`, {
      method,
      headers,
      body: body === undefined ? undefined : JSON.stringify(body),
    });
  }

  async createProfile(name: string): Promise<string> {
    const response = await this.send("POST", "/api/profiles", null, { name });
    assert.equal(response.status, 200);
    return (await response.json()).id;
  }

  async household(profileId: string, body: Record<string, unknown>) {
    return this.send("PUT", `/api/profiles/${profileId}/household-sources`, profileId, body);
  }

  async join(profileId: string) {
    const response = await this.household(profileId, { useHouseholdSources: true });
    assert.equal(response.status, 200, await response.clone().text());
  }

  async leave(profileId: string, householdLeave: "restore" | "copy") {
    const response = await this.household(profileId, {
      useHouseholdSources: false,
      householdLeave,
    });
    assert.equal(response.status, 200, await response.clone().text());
  }

  async sourceNames(profileId: string): Promise<string[]> {
    const response = await this.send("GET", "/api/sources", profileId);
    return ((await response.json()) as Array<{ name: string }>).map((row) => row.name);
  }

  /** Pushes source changes to the household list, or with [log] a profile's. */
  async pushSources(
    profileId: string,
    operations: Array<{ action: string; payload: Record<string, unknown>; entityType?: string }>,
    options: {
      log?: string;
      deviceId?: string;
      cursor?: number;
      generations?: Record<string, number>;
    } = {},
  ) {
    const log = options.log ?? HOUSEHOLD;
    const deviceId = options.deviceId ?? "phone";
    const query = log === HOUSEHOLD ? "?scope=household" : "";
    const response = await this.send("POST", `/api/sync/push${query}`, profileId, {
      deviceId,
      cursor: options.cursor,
      generations: options.generations,
      operations: operations.map((operation) => ({
        operationId: `op-${Math.random()}`,
        deviceId,
        profileId: log,
        entityType: operation.entityType ?? "source",
        entityId: operation.payload.id,
        action: operation.action,
        payload: operation.payload,
        createdAt: 5000,
      })),
    });
    assert.equal(response.status, 200);
    return response.json();
  }

  async pull(profileId: string, deviceId: string, scope?: "household") {
    const query = new URLSearchParams({ deviceId });
    if (scope) query.set("scope", scope);
    return this.send("GET", `/api/sync/pull?${query}`, profileId);
  }

  /**
   * What [deviceId] pulls: each operation as "action name" (or id for a
   * delete), and a join or leave as "join" or "leave".
   */
  async pulled(profileId: string, deviceId: string, scope?: "household") {
    const response = await this.pull(profileId, deviceId, scope);
    assert.equal(response.status, 200);
    const body = await response.json();
    return {
      cursor: body.cursor as number,
      snapshotRequired: body.snapshotRequired as boolean,
      changes: (
        body.operations as Array<{
          entityType: string;
          action: string;
          entityId: string;
          payload: any;
        }>
      ).map((operation) =>
        operation.entityType === "profile"
          ? operation.payload.useHouseholdSources
            ? "join"
            : "leave"
          : `${operation.action} ${operation.action === "delete" ? operation.entityId : operation.payload.name}`,
      ),
    };
  }

  async acknowledge(profileId: string, deviceId: string, cursor: number, scope?: "household") {
    const query = scope ? `?scope=${scope}` : "";
    return this.send("PATCH", `/api/sync/devices/${deviceId}/cursor${query}`, profileId, {
      cursor,
    });
  }

  async snapshot(profileId: string, scope?: "household") {
    const query = scope ? `?scope=${scope}` : "";
    return this.send("GET", `/api/sync/snapshot${query}`, profileId);
  }

  async pushProfileChange(
    profileId: string,
    payload: Record<string, unknown>,
    operationId = `op-${Math.random()}`,
  ) {
    const response = await this.send("POST", "/api/sync/push", profileId, {
      deviceId: "phone",
      operations: [
        {
          operationId,
          deviceId: "phone",
          profileId,
          entityType: "profile",
          entityId: profileId,
          action: "update",
          payload: { id: profileId, ...payload },
          createdAt: payload.updatedAt,
        },
      ],
    });
    assert.equal(response.status, 200);
    return response.json();
  }
}

test("the first profile to join starts the household list as a copy of its own", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    seedSources(jo, [{ name: "Netflix" }, { name: "NFLX", alias: "Netflix" }]);
    const before = householdGeneration();

    await api.join(jo);

    assert.deepEqual(list(HOUSEHOLD), {
      Netflix: { alias: null, providedBy: null },
      NFLX: { alias: "Netflix", providedBy: null },
    });
    // A copy: the profile keeps its own list, under its own ids.
    assert.deepEqual(list(jo), list(HOUSEHOLD));
    assert.equal(
      sourceIds(HOUSEHOLD).some((id) => sourceIds(jo).includes(id)),
      false,
    );
    assert.equal(householdGeneration(), before + 1);
    assert.equal(setting(jo).useHouseholdSources, 1);
    assert.ok(setting(jo).householdJoinedAt);
    assert.deepEqual(await api.sourceNames(jo), ["NFLX", "Netflix"]);
  });
});

test("a list copied with two sources of one name keeps one of them", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    seedSources(jo, [
      { name: "Netflix" },
      { name: " netflix" },
      { name: "NFLX", alias: " netflix" },
    ]);

    await api.join(jo);

    assert.deepEqual(list(HOUSEHOLD), {
      NFLX: { alias: "Netflix", providedBy: null },
      Netflix: { alias: null, providedBy: null },
    });
  });
});

test("joining a list in use switches to it without adding the profile's sources", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    const sid = await api.createProfile("Sid");
    await api.join(jo);
    seedSources(HOUSEHOLD, [{ name: "Max" }, { name: "Netflix" }]);
    seedSources(sid, [{ name: "netflix ", providedBy: "Max" }, { name: "Hulu" }, { name: "Max" }]);
    const before = householdGeneration();

    await api.join(sid);

    assert.deepEqual(list(HOUSEHOLD), {
      Max: { alias: null, providedBy: null },
      Netflix: { alias: null, providedBy: null },
    });
    assert.equal(householdGeneration(), before);
    assert.deepEqual(await api.sourceNames(sid), ["Max", "Netflix"]);
    // Kept for a leave that restores it.
    assert.equal(Object.keys(list(sid)).length, 3);
  });
});

test("leaving restores the profile's own list, and the list stays for those still using it", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    const sid = await api.createProfile("Sid");
    seedSources(sid, [{ name: "Old Sid Source" }]);
    await api.join(jo);
    await api.join(sid);
    seedSources(HOUSEHOLD, [{ name: "Shared" }]);
    const before = householdGeneration();

    await api.leave(sid, "restore");

    assert.deepEqual(await api.sourceNames(sid), ["Old Sid Source"]);
    assert.deepEqual(await api.sourceNames(jo), ["Shared"]);
    assert.equal(setting(sid).useHouseholdSources, 0);
    assert.equal(setting(sid).householdJoinedAt, null);
    assert.equal(householdGeneration(), before);
  });
});

test("leaving with a copy adds the household's sources to the profile's, as changes its devices pull", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    const sid = await api.createProfile("Sid");
    seedSources(sid, [
      { name: "Old Sid Source", providedBy: "max" },
      { name: "max" },
      { name: "Netflix" },
    ]);
    await api.join(jo);
    await api.join(sid);
    seedSources(HOUSEHOLD, [
      { name: "Netflix" },
      { name: "HBO", alias: "Max" },
      { name: "Max", providedBy: "Netflix" },
    ]);
    db.prepare("UPDATE sources SET type = 'live', suspendedAt = 2000 WHERE id = ?").run(
      `${HOUSEHOLD}-Max`,
    );
    const ownIds = sourceIds(sid);

    await api.leave(sid, "copy");

    assert.deepEqual(list(sid), {
      HBO: { alias: "Max", providedBy: null },
      Max: { alias: null, providedBy: "Netflix" },
      Netflix: { alias: null, providedBy: null },
      // Its own sources stay, and so do their links.
      "Old Sid Source": { alias: null, providedBy: "Max" },
    });
    // A source both had keeps its id here and takes the household's version.
    const max = db.prepare("SELECT * FROM sources WHERE id = ?").get(`${sid}-max`) as Record<
      string,
      unknown
    >;
    assert.equal(max.type, "live");
    assert.equal(max.suspendedAt, 2000);
    assert.equal(max.detailsVersion, 2);
    assert.equal(max.availabilityVersion, 2);
    assert.equal(max.relationshipVersion, 2);
    const unchanged = db
      .prepare("SELECT detailsVersion FROM sources WHERE id = ?")
      .get(`${sid}-Netflix`) as { detailsVersion: number };
    assert.equal(unchanged.detailsVersion, 1);

    const pull = await (
      await api.send("GET", "/api/sync/pull?deviceId=tablet&since=0", sid)
    ).json();
    const sourceOps = (
      pull.operations as Array<{ entityType: string; action: string; payload: { name: string } }>
    )
      .filter((op) => op.entityType === "source")
      .map((op) => `${op.action} ${op.payload.name}`);
    // Netflix is unchanged, so it sends nothing; a source comes after the
    // ones it links to.
    assert.deepEqual(sourceOps, ["update Max", "create HBO"]);
    assert.ok(ownIds.every((id) => sourceIds(sid).includes(id)));
  });
});

test("the last profile to leave deletes the household list", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    const sid = await api.createProfile("Sid");
    seedSources(jo, [{ name: "Netflix" }]);
    await api.join(jo);
    await api.join(sid);

    await api.leave(jo, "restore");
    assert.deepEqual(Object.keys(list(HOUSEHOLD)), ["Netflix"]);
    const before = householdGeneration();

    await api.leave(sid, "copy");

    assert.deepEqual(list(HOUSEHOLD), {});
    assert.deepEqual(Object.keys(list(sid)), ["Netflix"]);
    assert.equal(householdGeneration(), before + 1);
  });
});

test("leaving needs a choice, and choosing what is already set changes nothing", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    seedSources(jo, [{ name: "Netflix" }]);
    await api.join(jo);
    const generation = householdGeneration();

    const refused = await api.household(jo, { useHouseholdSources: false });
    assert.equal(refused.status, 400);
    assert.equal(setting(jo).useHouseholdSources, 1);

    await api.join(jo);
    assert.equal(householdGeneration(), generation);
    assert.deepEqual(Object.keys(list(HOUSEHOLD)), ["Netflix"]);

    const status = await (
      await api.send("GET", `/api/profiles/${jo}/household-sources`, jo)
    ).json();
    assert.equal(status.useHouseholdSources, 1);
    assert.equal(status.ownSourceCount, 1);
    assert.equal(status.householdInUse, false);
    assert.equal(status.ownOnlyCount, 0);
    assert.equal(status.householdOnlyCount, 0);

    const sid = await api.createProfile("Sid");
    const sidStatus = await (
      await api.send("GET", `/api/profiles/${sid}/household-sources`, sid)
    ).json();
    assert.equal(sidStatus.householdInUse, true);
  });
});

test("the leave dialog compares the profile's own list with the household's by name", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    const sid = await api.createProfile("Sid");
    await api.join(jo);
    await api.join(sid);
    seedSources(HOUSEHOLD, [{ name: "Max" }, { name: "Netflix" }, { name: "Peacock" }]);
    seedSources(sid, [{ name: "netflix " }, { name: "Hulu" }]);

    const status = await (
      await api.send("GET", `/api/profiles/${sid}/household-sources`, sid)
    ).json();
    assert.equal(status.ownSourceCount, 2);
    assert.equal(status.ownOnlyCount, 1);
    assert.equal(status.householdOnlyCount, 2);
  });
});

test("a new profile uses the household list while one is in use", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    assert.equal(setting(jo).useHouseholdSources, 0);
    await api.join(jo);
    const sid = await api.createProfile("Sid");
    assert.equal(setting(sid).useHouseholdSources, 1);
    assert.ok(setting(sid).householdJoinedAt);
    assert.equal(setting(sid).searchForMatches, 1);
  });
});

test("deleting the last profile using the household list deletes it", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    const sid = await api.createProfile("Sid");
    seedSources(jo, [{ name: "Netflix" }]);
    await api.join(jo);

    assert.equal((await api.send("DELETE", `/api/profiles/${jo}`, sid)).status, 200);

    assert.deepEqual(list(HOUSEHOLD), {});
    assert.equal(setting(sid).useHouseholdSources, 0);
  });
});

test("a device joins and leaves through its profile change, newest change winning", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    const sid = await api.createProfile("Sid");
    await api.join(jo);
    seedSources(HOUSEHOLD, [{ name: "Shared" }]);
    seedSources(sid, [{ name: "Sid Source" }]);

    const joined = await api.pushProfileChange(sid, {
      useHouseholdSources: true,
      updatedAt: 5000,
    });
    assert.equal(joined.applied, 1);
    assert.equal(setting(sid).useHouseholdSources, 1);
    assert.equal(setting(sid).householdJoinedAt, 5000);
    assert.deepEqual(Object.keys(list(HOUSEHOLD)), ["Shared"]);

    // A leave made before the join loses to it.
    const stale = await api.pushProfileChange(sid, {
      useHouseholdSources: false,
      householdLeave: "restore",
      updatedAt: 4000,
    });
    assert.equal(stale.applied, 0);
    assert.equal(setting(sid).useHouseholdSources, 1);

    const left = await api.pushProfileChange(sid, {
      useHouseholdSources: false,
      householdLeave: "copy",
      updatedAt: 6000,
    });
    assert.equal(left.applied, 1);
    assert.deepEqual(Object.keys(list(sid)), ["Shared", "Sid Source"]);
  });
});

test("changes to the household list are logged under it, for every profile using it", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    const sid = await api.createProfile("Sid");
    seedSources(jo, [{ name: "Netflix" }]);
    seedSources(sid, [{ name: "Hulu" }]);
    await api.join(jo);
    await api.join(sid);

    // A web edit by Jo, and a device change by Sid, reach the other.
    const created = await api.send("POST", "/api/sources", jo, { name: "Max", type: "streaming" });
    assert.equal(created.status, 200);
    const pushed = await api.pushSources(
      sid,
      [{ action: "create", payload: { id: "src-peacock", name: "Peacock", type: "streaming" } }],
      { deviceId: "sid-phone" },
    );
    assert.equal(pushed.applied, 1, JSON.stringify(pushed));
    assert.deepEqual((await api.pulled(sid, "sid-phone", "household")).changes, ["create Max"]);
    assert.deepEqual((await api.pulled(jo, "jo-phone", "household")).changes, [
      "create Max",
      "create Peacock",
    ]);

    // None of it is in either profile's own log, which has only the join,
    // for the profile's devices to switch lists.
    assert.deepEqual((await api.pulled(jo, "jo-phone")).changes, ["join"]);
    assert.deepEqual((await api.pulled(sid, "sid-phone")).changes, ["join"]);
  });
});

test("a profile that doesn't use the household list cannot sync it", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    const pat = await api.createProfile("Pat");
    seedSources(jo, [{ name: "Netflix" }]);
    await api.join(jo);
    db.prepare("UPDATE profiles SET useHouseholdSources = 0 WHERE id = ?").run(pat);

    const pushed = await api.pushSources(pat, [
      { action: "create", payload: { id: "src-pat", name: "Pat's", type: "streaming" } },
    ]);
    assert.equal(pushed.applied, 0);
    assert.equal(pushed.errors.length, 1);
    assert.deepEqual(Object.keys(list(HOUSEHOLD)), ["Netflix"]);
    assert.equal(count("SELECT COUNT(*) AS n FROM sync_operations WHERE entityType = 'source'"), 0);

    assert.equal((await api.pull(pat, "pat-phone", "household")).status, 409);
    assert.equal((await api.snapshot(pat, "household")).status, 409);
    assert.equal((await api.acknowledge(pat, "pat-phone", 0, "household")).status, 409);
    assert.equal(count("SELECT COUNT(*) AS n FROM sync_devices WHERE profileId = ?", HOUSEHOLD), 0);
  });
});

test("the household log takes only household source changes", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    await api.join(jo);

    const show = await api.pushSources(jo, [
      { action: "create", entityType: "show", payload: { id: "show-1", title: "A Show" } },
    ]);
    assert.equal(show.errors.length, 1);
    // A change made to Jo's own list, sent to the household log.
    const own = await api.send("POST", "/api/sync/push?scope=household", jo, {
      deviceId: "phone",
      operations: [
        {
          operationId: "op-own",
          deviceId: "phone",
          profileId: jo,
          entityType: "source",
          entityId: "src-own",
          action: "create",
          payload: { id: "src-own", name: "Own", type: "streaming" },
          createdAt: 5000,
        },
      ],
    });
    assert.equal((await own.json()).errors.length, 1);
    assert.deepEqual(list(HOUSEHOLD), {});
    assert.equal(count("SELECT COUNT(*) AS n FROM sync_operations WHERE entityType = 'source'"), 0);
  });
});

test("a profile's source changes go to its own list, even while it uses the household's", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    seedSources(jo, [{ name: "Netflix" }]);
    await api.join(jo);

    // Made to Jo's own list on a device that had not yet learned of the join.
    const pushed = await api.pushSources(
      jo,
      [{ action: "create", payload: { id: "src-hulu", name: "Hulu", type: "streaming" } }],
      { log: jo },
    );
    assert.equal(pushed.applied, 1, JSON.stringify(pushed));
    assert.deepEqual(Object.keys(list(jo)), ["Hulu", "Netflix"]);
    assert.deepEqual(Object.keys(list(HOUSEHOLD)), ["Netflix"]);

    // The profile's snapshot carries its own list; the household's, the shared one.
    const profileSnapshot = await (await api.snapshot(jo)).json();
    assert.deepEqual(
      profileSnapshot.sources.map((row: { name: string }) => row.name),
      ["Hulu", "Netflix"],
    );
    const householdSnapshot = await (await api.snapshot(jo, "household")).json();
    assert.deepEqual(
      householdSnapshot.sources.map((row: { name: string }) => row.name),
      ["Netflix"],
    );
    assert.equal(householdSnapshot.shows, undefined);
    assert.equal(householdSnapshot.cursor, (await api.pulled(jo, "x", "household")).cursor);
    assert.notEqual(householdSnapshot.cursor, profileSnapshot.cursor);
  });
});

test("the household log has its own devices, purge point and generation", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    const sid = await api.createProfile("Sid");
    seedSources(jo, [{ name: "Netflix" }]);
    await api.join(jo);
    await api.join(sid);
    const netflix = sourceIds(HOUSEHOLD)[0];

    const deleted = await api.send("DELETE", `/api/sources/${netflix}`, jo);
    assert.equal(deleted.status, 200);
    const tombstones = () =>
      count("SELECT COUNT(*) AS n FROM sync_tombstones WHERE profileId = ?", HOUSEHOLD);
    assert.equal(tombstones(), 1);

    // Each profile's device registers with the household log, and it is
    // purged only once both have its changes.
    const joPull = await api.pulled(jo, "jo-phone", "household");
    assert.deepEqual(joPull.changes, [`delete ${netflix}`]);
    await api.pulled(sid, "sid-phone", "household");
    assert.equal((await api.acknowledge(jo, "jo-phone", joPull.cursor, "household")).status, 200);
    assert.equal(tombstones(), 1);
    // Acknowledging Sid's own log purges nothing of the household's.
    await api.acknowledge(sid, "sid-phone", joPull.cursor);
    assert.equal(tombstones(), 1);
    await api.acknowledge(sid, "sid-phone", joPull.cursor, "household");
    assert.equal(tombstones(), 0);

    // A device that missed the purged change must reload the household list.
    const stale = await api.pushSources(
      sid,
      [{ action: "create", payload: { id: "src-x", name: "X", type: "streaming" } }],
      { deviceId: "sid-tablet", cursor: 0 },
    );
    assert.equal(stale.snapshotRequired, true);
    assert.equal(stale.applied, 0);
    assert.equal((await api.pulled(sid, "sid-tablet", "household")).snapshotRequired, true);
    assert.equal((await api.pulled(jo, "jo-tablet")).snapshotRequired, false);

    // The household push is judged by the household generation alone.
    const generation = householdGeneration();
    const resetPush = await api.pushSources(
      sid,
      [{ action: "create", payload: { id: "src-y", name: "Y", type: "streaming" } }],
      { cursor: joPull.cursor, generations: { profile: 99, householdSources: generation + 1 } },
    );
    assert.equal(resetPush.applied, 0);
    assert.deepEqual(resetPush.resetRequired, { profile: false, householdSources: true });
    const ownPush = await api.pushSources(
      sid,
      [{ action: "create", payload: { id: "src-z", name: "Z", type: "streaming" } }],
      {
        log: sid,
        cursor: joPull.cursor,
        generations: { profile: 0, householdSources: generation + 1 },
      },
    );
    assert.equal(ownPush.applied, 1, JSON.stringify(ownPush));
  });
});

test("Search for Matches is the profile's, from the web app or a device", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    const sid = await api.createProfile("Sid");

    const patched = await api.send("PATCH", `/api/profiles/${jo}`, jo, {
      searchForMatches: false,
    });
    assert.equal(patched.status, 200);
    assert.equal((await patched.json()).searchForMatches, 0);
    assert.equal(setting(sid).searchForMatches, 1);
    // Logged, so Jo's devices pull it.
    const logged = await (await api.pull(jo, "jo-phone")).json();
    assert.deepEqual(
      logged.operations.map(
        (operation: { payload: { searchForMatches?: boolean } }) =>
          operation.payload.searchForMatches,
      ),
      [false],
    );

    const pushed = await api.pushProfileChange(jo, {
      searchForMatches: true,
      updatedAt: Date.now() + 1000,
    });
    assert.equal(pushed.applied, 1);
    assert.equal(setting(jo).searchForMatches, 1);

    const refused = await api.send("PATCH", `/api/profiles/${jo}`, jo, { searchForMatches: "no" });
    assert.equal(refused.status, 400);
  });
});

test("the migration gives every profile the account's settings", () => {
  const migrate = (settings: Record<string, string>) => {
    const old = baselineDatabase();
    old.function("match_key", (value: unknown) => value);
    old.exec("INSERT INTO profiles (id, name) VALUES ('jo', 'Jo'), ('sid', 'Sid')");
    old.exec(
      "INSERT INTO sources (id, userId, profileId, name, type) VALUES ('h', 'local', '__household__', 'Shared', 'streaming'), ('o', 'local', 'jo', 'Own', 'streaming')",
    );
    for (const [key, value] of Object.entries(settings)) {
      old
        .prepare("INSERT INTO account_settings (accountId, key, value) VALUES ('local', ?, ?)")
        .run(key, value);
    }
    applyMigrations(old, 48);
    return old;
  };

  const shared = migrate({
    householdSources: "true",
    enableAI: "false",
    showRecommendations: "false",
  });
  const rows = shared
    .prepare(
      "SELECT useHouseholdSources, householdJoinedAt, searchForMatches FROM profiles ORDER BY id",
    )
    .all() as Array<{
    useHouseholdSources: number;
    householdJoinedAt: number | null;
    searchForMatches: number;
  }>;
  assert.deepEqual(
    rows.map((row) => [row.useHouseholdSources, row.searchForMatches, row.householdJoinedAt! > 0]),
    [
      [1, 0, true],
      [1, 0, true],
    ],
  );
  assert.deepEqual(shared.prepare("SELECT key FROM account_settings").all(), [
    { key: "showRecommendations" },
  ]);
  assert.deepEqual(shared.prepare("SELECT id FROM sources ORDER BY id").all(), [
    { id: "h" },
    { id: "o" },
  ]);

  const own = migrate({ householdSources: "false" });
  assert.deepEqual(
    own.prepare("SELECT useHouseholdSources, searchForMatches FROM profiles").all(),
    [
      { useHouseholdSources: 0, searchForMatches: 1 },
      { useHouseholdSources: 0, searchForMatches: 1 },
    ],
  );
  // The household list exists only while a profile uses it.
  assert.deepEqual(own.prepare("SELECT id FROM sources").all(), [{ id: "o" }]);
});

// Backups (the backup import rules in docs/architecture.md).

async function exportProfile(api: Api, profileId: string): Promise<Record<string, any>> {
  const response = await api.send("GET", "/api/export?type=all", profileId);
  assert.equal(response.status, 200);
  return response.json();
}

/** [backup] with [changes], hashed again as an export would be. */
function edited(backup: Record<string, any>, changes: Record<string, unknown>) {
  const { integrityHash: _old, ...rest } = { ...backup, ...changes };
  void _old;
  return { ...rest, integrityHash: computeIntegrityHash(rest) };
}

async function restore(
  api: Api,
  profileId: string,
  backup: Record<string, any>,
  strategy: "replace" | "additive",
) {
  const response = await api.send("POST", "/api/import", profileId, { backup, strategy });
  assert.equal(response.status, 200, await response.clone().text());
}

test("a profile backup carries the household list it uses and its own", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    seedSources(jo, [{ name: "Netflix" }]);
    await api.join(jo);
    seedSources(jo, [{ name: "Old" }]);

    const backup = await exportProfile(api, jo);

    assert.equal(backup.profile.useHouseholdSources, 1);
    assert.equal(backup.profile.searchForMatches, 1);
    assert.deepEqual(
      backup.sources.map((s: { name: string }) => s.name),
      ["Netflix"],
    );
    assert.deepEqual(backup.ownSources.map((s: { name: string }) => s.name).sort(), [
      "Netflix",
      "Old",
    ]);

    await api.leave(jo, "restore");
    const own = await exportProfile(api, jo);
    assert.equal(own.profile.useHouseholdSources, 0);
    assert.equal(own.ownSources, undefined);
  });
});

test("a Replace keeps the target's list and restores each list the backup has", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    seedSources(jo, [{ name: "Max" }, { name: "HBO", alias: "Max" }]);
    await api.join(jo);
    seedSources(jo, [{ name: "Old" }]);
    const backup = await exportProfile(api, jo);

    // Into a profile using the household list: both lists.
    seedSources(HOUSEHOLD, [{ name: "Later" }]);
    db.prepare("DELETE FROM sources WHERE profileId = ? AND name = 'Old'").run(jo);
    const before = householdGeneration();
    await restore(api, jo, backup, "replace");
    assert.deepEqual(Object.keys(list(HOUSEHOLD)), ["HBO", "Max"]);
    assert.deepEqual(list(HOUSEHOLD).HBO, { alias: "Max", providedBy: null });
    assert.deepEqual(Object.keys(list(jo)), ["HBO", "Max", "Old"]);
    assert.equal(householdGeneration(), before + 1);
    assert.equal(setting(jo).useHouseholdSources, 1);

    // Into a profile using its own list: its own list only.
    const pat = await api.createProfile("Pat");
    await api.leave(pat, "restore");
    seedSources(pat, [{ name: "Pat's" }]);
    await restore(api, pat, backup, "replace");
    assert.deepEqual(Object.keys(list(pat)), ["HBO", "Max", "Old"]);
    assert.deepEqual(Object.keys(list(HOUSEHOLD)), ["HBO", "Max"]);
    assert.equal(setting(pat).useHouseholdSources, 0);
  });
});

test("a backup from before profiles chose restores its list into a profile's own", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    seedSources(jo, [{ name: "Netflix" }]);
    await api.join(jo);
    const exported = await exportProfile(api, jo);
    const { ownSources: _own, ...rest } = exported;
    void _own;
    const old = edited(
      { ...rest, profile: { ...exported.profile, useHouseholdSources: undefined } },
      {
        backupFormat: 11,
        settings: { householdSources: true, enableAI: false, showRecommendations: true },
      },
    );

    const pat = await api.createProfile("Pat");
    await api.leave(pat, "restore");
    await restore(api, pat, old, "replace");
    assert.deepEqual(Object.keys(list(pat)), ["Netflix"]);

    // A profile using the household list keeps its own as it was.
    seedSources(jo, [{ name: "Kept" }]);
    await restore(api, jo, old, "replace");
    assert.deepEqual(Object.keys(list(HOUSEHOLD)), ["Netflix"]);
    assert.ok("Kept" in list(jo));
  });
});

test("a Merge adds to each list the target uses", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    seedSources(jo, [{ name: "Netflix" }]);
    await api.join(jo);
    seedSources(jo, [{ name: "Old" }]);
    const backup = await exportProfile(api, jo);
    db.prepare("DELETE FROM sources").run();
    seedSources(HOUSEHOLD, [{ name: "netflix" }, { name: "Hulu" }]);

    await restore(api, jo, backup, "additive");

    assert.deepEqual(Object.keys(list(HOUSEHOLD)), ["Hulu", "netflix"]);
    assert.deepEqual(Object.keys(list(jo)), ["Netflix", "Old"]);
  });
});

test("Search for Matches comes from the backup on Replace, and stays on a Merge", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    await api.send("PATCH", `/api/profiles/${jo}`, jo, { searchForMatches: false });
    const off = await exportProfile(api, jo);
    await api.send("PATCH", `/api/profiles/${jo}`, jo, { searchForMatches: true });

    await restore(api, jo, off, "additive");
    assert.equal(setting(jo).searchForMatches, 1);

    await restore(api, jo, off, "replace");
    assert.equal(setting(jo).searchForMatches, 0);
    // Logged, so the profile's devices pull it.
    const pulled = await (await api.pull(jo, "jo-phone")).json();
    assert.deepEqual(
      pulled.operations.map(
        (operation: { payload: { searchForMatches?: boolean } }) =>
          operation.payload.searchForMatches,
      ),
      [false, true, false],
    );

    // From before profiles had it: the account's setting.
    const old = edited(off, {
      backupFormat: 11,
      profile: { ...off.profile, searchForMatches: undefined },
      settings: { enableAI: true, showRecommendations: true },
    });
    await restore(api, jo, old, "replace");
    assert.equal(setting(jo).searchForMatches, 1);
  });
});

test("a full backup restores each profile's settings, and an older one the account's", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    const sid = await api.createProfile("Sid");
    seedSources(jo, [{ name: "Netflix" }]);
    await api.join(jo);
    await api.send("PATCH", `/api/profiles/${sid}`, sid, { searchForMatches: false });
    const response = await api.send("GET", "/api/export?type=full", jo);
    const full = await response.json();
    const joinedAt = setting(jo).householdJoinedAt;

    await restore(api, jo, full, "replace");
    assert.deepEqual(setting(jo), {
      useHouseholdSources: 1,
      householdJoinedAt: joinedAt,
      searchForMatches: 1,
    });
    assert.deepEqual(setting(sid), {
      useHouseholdSources: 0,
      householdJoinedAt: null,
      searchForMatches: 0,
    });
    assert.deepEqual(Object.keys(list(HOUSEHOLD)), ["Netflix"]);

    // From before profiles chose: every profile shares, and none searches.
    const strip = ({
      useHouseholdSources: _u,
      householdJoinedAt: _j,
      searchForMatches: _s,
      ...p
    }: any) => p;
    const old = edited(full, {
      backupFormat: 11,
      profiles: full.profiles.map(strip),
      accountSettings: [
        { accountId: "local", key: "householdSources", value: "true", updatedAt: 1 },
        { accountId: "local", key: "enableAI", value: "false", updatedAt: 1 },
      ],
    });
    await restore(api, jo, old, "replace");
    for (const id of [jo, sid]) {
      assert.equal(setting(id).useHouseholdSources, 1);
      assert.equal(setting(id).householdJoinedAt, full.exportedAt);
      assert.equal(setting(id).searchForMatches, 0);
    }

    // A household list nobody uses is not kept.
    const unused = edited(full, {
      profiles: full.profiles.map((p: any) => ({ ...p, useHouseholdSources: 0 })),
    });
    await restore(api, jo, unused, "replace");
    assert.deepEqual(list(HOUSEHOLD), {});
  });
});
