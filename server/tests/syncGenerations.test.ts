import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

// A restore or wipe on the server reaches devices through sync
// generations (server/services/syncGenerations.ts, docs/sync-scenarios.md
// scenario 15).

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-sync-generations-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const dataIORoutes = (await import("../routes/dataIO")).default;
const profilesRoutes = (await import("../routes/profiles")).default;
const syncRoutes = (await import("../routes/sync")).default;
const accountSettingsRoutes = (await import("../routes/accountSettings")).default;
const { computeIntegrityHash } = await import("../routes/dataIO");
const { BACKUP_FORMAT_VERSION } = await import("../backupFormat");
const { resetServerStartForTesting } = await import("../serverStarts");

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec(
    "DELETE FROM shows; DELETE FROM profiles; DELETE FROM sources; DELETE FROM recommendations; DELETE FROM contacts; DELETE FROM sync_operations; DELETE FROM sync_devices; DELETE FROM sync_generations; DELETE FROM account_settings; DELETE FROM server_starts;",
  );
  resetServerStartForTesting();
});

type Generations = { profile: number; householdSources: number };
type ServerStart = { number: number; id: string };

function setHouseholdSources(on: boolean) {
  db.prepare(
    "INSERT OR REPLACE INTO account_settings (accountId, key, value, updatedAt) VALUES ('local', 'householdSources', ?, 0)",
  ).run(JSON.stringify(on));
}

function setAccountToggle(key: string, value: boolean) {
  db.prepare(
    "INSERT OR REPLACE INTO account_settings (accountId, key, value, updatedAt) VALUES ('local', ?, ?, 0)",
  ).run(key, JSON.stringify(value));
}

function accountToggle(key: string): unknown {
  const row = db
    .prepare("SELECT value FROM account_settings WHERE accountId = 'local' AND key = ?")
    .get(key) as { value: string } | undefined;
  return row ? JSON.parse(row.value) : undefined;
}

function insertSource(profileId: string, name: string) {
  db.prepare(
    "INSERT INTO sources (id, userId, profileId, name, type, isActive, updatedAt) VALUES (?, 'local', ?, ?, 'streaming', 1, 1000)",
  ).run(`${profileId}-${name}`, profileId, name);
}

function insertShow(profileId: string, title: string) {
  db.prepare(
    "INSERT INTO shows (id, userId, profileId, title, status, updatedAt) VALUES (?, 'local', ?, ?, 'watching', 1000)",
  ).run(`${profileId}-${title}`, profileId, title);
}

function insertRecommendation(profileId: string, title: string) {
  db.prepare(
    "INSERT INTO recommendations (id, userId, profileId, title, updatedAt) VALUES (?, 'local', ?, ?, 1000)",
  ).run(`${profileId}-${title}`, profileId, title);
}

function insertContact(profileId: string, name: string) {
  db.prepare(
    "INSERT INTO contacts (id, userId, profileId, name, updatedAt) VALUES (?, 'local', ?, ?, 1000)",
  ).run(`${profileId}-${name}`, profileId, name);
}

function names(table: "shows" | "recommendations", profileId: string): string[] {
  return (
    db
      .prepare(`SELECT title FROM ${table} WHERE profileId = ? ORDER BY title`)
      .all(profileId) as Array<{ title: string }>
  ).map((row) => row.title);
}

function nameList(table: "sources" | "contacts", profileId: string): string[] {
  return (
    db
      .prepare(`SELECT name FROM ${table} WHERE profileId = ? ORDER BY name`)
      .all(profileId) as Array<{ name: string }>
  ).map((row) => row.name);
}

function backup(type: "mytv-backup-all" | "mytv-backup-shows", profileId: string) {
  const complete = type === "mytv-backup-all";
  const payload = {
    type,
    backupFormat: BACKUP_FORMAT_VERSION,
    exportedAt: 1000,
    profileId,
    shows: [{ title: "Restored Show", status: "watching", tmdbId: 1, updatedAt: 2000 }],
    sources: complete
      ? [{ id: "b-src", name: "Restored Source", type: "streaming", isActive: 1, updatedAt: 2000 }]
      : [],
    recommendations: complete ? [{ title: "Restored Rec", tmdbId: 2, createdAt: 2000 }] : [],
    contacts: complete
      ? [
          {
            name: "Restored Friend",
            friendProfileId: "friend-1",
            updatedAt: 2000,
          },
        ]
      : [],
    profile: null,
    settings: { householdSources: false, enableAI: false, showRecommendations: false },
  };
  return { ...payload, integrityHash: computeIntegrityHash(payload) };
}

async function withApp(run: (api: Api) => Promise<void>) {
  const app = express();
  app.use(express.json({ limit: "50mb" }));
  [profilesRoutes, dataIORoutes, syncRoutes, accountSettingsRoutes].forEach((route) =>
    app.use(route),
  );
  const server = await new Promise<import("node:http").Server>((resolve) => {
    const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
  });
  const address = server.address();
  if (!address || typeof address === "string")
    throw new Error("Expected in-process server address");
  try {
    await run(new Api(`http://127.0.0.1:${address.port}`));
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
}

class Api {
  constructor(readonly baseUrl: string) {}

  async createProfile(name: string): Promise<string> {
    const response = await fetch(`${this.baseUrl}/api/profiles`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ name }),
    });
    assert.equal(response.status, 200);
    return (await response.json()).id;
  }

  async import(profileId: string, body: Record<string, unknown>) {
    const response = await fetch(`${this.baseUrl}/api/import`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-profile-id": profileId },
      body: JSON.stringify(body),
    });
    assert.equal(response.status, 200, await response.clone().text());
  }

  async deleteAll(profileId: string) {
    const response = await fetch(`${this.baseUrl}/api/data`, {
      method: "DELETE",
      headers: { "x-profile-id": profileId },
    });
    assert.equal(response.status, 200, await response.clone().text());
  }

  async generations(profileId: string): Promise<Generations> {
    const response = await fetch(`${this.baseUrl}/api/sync/pull?deviceId=reader&since=0`, {
      headers: { "x-profile-id": profileId },
    });
    assert.equal(response.status, 200);
    return (await response.json()).generations;
  }

  /** A device's generations read, with what it last synced against. */
  async checkIn(
    profileId: string,
    known: { profileGeneration?: number; cursor?: number; start?: ServerStart },
  ): Promise<{ generations: Generations; serverStart: ServerStart }> {
    const query = new URLSearchParams();
    if (known.profileGeneration !== undefined) {
      query.set("profileGeneration", String(known.profileGeneration));
    }
    if (known.cursor !== undefined) query.set("cursor", String(known.cursor));
    if (known.start) {
      query.set("startNumber", String(known.start.number));
      query.set("startId", known.start.id);
    }
    const response = await fetch(`${this.baseUrl}/api/sync/generations?${query}`, {
      headers: { "x-profile-id": profileId },
    });
    assert.equal(response.status, 200);
    return await response.json();
  }

  async push(
    profileId: string,
    generations: Partial<Generations> | undefined,
    entityType: "show" | "source",
  ) {
    const id = `${entityType}-${Math.random().toString(36).slice(2)}`;
    const payload =
      entityType === "show"
        ? { id, title: "Pushed Show", status: "watching", updatedAt: 3000 }
        : { id, name: `Pushed ${id}`, type: "streaming", isActive: true, updatedAt: 3000 };
    const response = await fetch(`${this.baseUrl}/api/sync/push`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-profile-id": profileId },
      body: JSON.stringify({
        deviceId: "phone",
        generations,
        operations: [
          {
            operationId: `op-${id}`,
            deviceId: "phone",
            profileId,
            entityType,
            entityId: id,
            action: "create",
            payload,
            createdAt: 3000,
          },
        ],
      }),
    });
    assert.equal(response.status, 200);
    const body = await response.json();
    const stored = db
      .prepare("SELECT operationId FROM sync_operations WHERE operationId = ?")
      .get(`op-${id}`);
    return { body, applied: body.applied === 1, stored: stored !== undefined };
  }
}

test("a profile Replace raises the profile's generation, and a device behind it is refused", async () => {
  await withApp(async (api) => {
    setHouseholdSources(false);
    const profileId = await api.createProfile("Jo");
    const before = await api.generations(profileId);

    await api.import(profileId, {
      backup: backup("mytv-backup-all", profileId),
      strategy: "replace",
    });

    const after = await api.generations(profileId);
    assert.equal(after.profile, before.profile + 1);
    assert.equal(after.householdSources, before.householdSources);

    const stale = await api.push(profileId, before, "show");
    assert.equal(stale.applied, false);
    assert.equal(stale.stored, false);
    assert.equal(stale.body.resetRequired.profile, true);
    assert.equal(stale.body.errors.length, 1);
    assert.deepEqual(names("shows", profileId), ["Restored Show"]);

    const current = await api.push(profileId, after, "show");
    assert.equal(current.applied, true);
    assert.equal(current.body.resetRequired.profile, false);

    // An app from before generations sends none and is not checked.
    const unversioned = await api.push(profileId, undefined, "show");
    assert.equal(unversioned.applied, true);
  });
});

test("a device whose generation is ahead of the server's is refused too", async () => {
  await withApp(async (api) => {
    const profileId = await api.createProfile("Jo");
    const { profile, householdSources } = await api.generations(profileId);

    const ahead = await api.push(profileId, { profile: profile + 3, householdSources }, "show");

    assert.equal(ahead.applied, false);
    assert.equal(ahead.body.resetRequired.profile, true);
  });
});

test("a profile Replace touches only the profile's own data and leaves account settings alone", async () => {
  await withApp(async (api) => {
    setHouseholdSources(false);
    setAccountToggle("enableAI", true);
    const jo = await api.createProfile("Jo");
    const sid = await api.createProfile("Sid");
    insertSource(jo, "Old Jo Source");
    insertSource(sid, "Sid Source");
    insertShow(sid, "Sid Show");
    insertContact(jo, "Old Friend");
    const sidBefore = await api.generations(sid);

    await api.import(jo, { backup: backup("mytv-backup-all", jo), strategy: "replace" });

    assert.deepEqual(nameList("sources", jo), ["Restored Source"]);
    assert.deepEqual(nameList("sources", sid), ["Sid Source"]);
    assert.deepEqual(names("shows", sid), ["Sid Show"]);
    // Friends are replaced, not added to.
    assert.deepEqual(nameList("contacts", jo), ["Restored Friend"]);
    assert.equal(accountToggle("householdSources"), false);
    assert.equal(accountToggle("enableAI"), true);
    assert.deepEqual(await api.generations(sid), sidBefore);
  });
});

test("a shows-only Replace replaces the shows and keeps everything else", async () => {
  await withApp(async (api) => {
    setHouseholdSources(true);
    const profileId = await api.createProfile("Jo");
    insertShow(profileId, "Old Show");
    insertSource("__household__", "Shared Source");
    insertRecommendation(profileId, "Kept Rec");
    insertContact(profileId, "Kept Friend");
    const before = await api.generations(profileId);

    await api.import(profileId, {
      backup: backup("mytv-backup-shows", profileId),
      strategy: "replace",
    });

    assert.deepEqual(names("shows", profileId), ["Restored Show"]);
    assert.deepEqual(nameList("sources", "__household__"), ["Shared Source"]);
    assert.deepEqual(names("recommendations", profileId), ["Kept Rec"]);
    assert.deepEqual(nameList("contacts", profileId), ["Kept Friend"]);
    const after = await api.generations(profileId);
    assert.equal(after.profile, before.profile + 1);
    assert.equal(after.householdSources, before.householdSources);
  });
});

test("a Replace that rewrites the household list asks other profiles' devices only about sources", async () => {
  await withApp(async (api) => {
    setHouseholdSources(true);
    const jo = await api.createProfile("Jo");
    const sid = await api.createProfile("Sid");
    insertSource("__household__", "Old Shared Source");
    const sidBefore = await api.generations(sid);

    await api.import(jo, { backup: backup("mytv-backup-all", jo), strategy: "replace" });

    assert.deepEqual(nameList("sources", "__household__"), ["Restored Source"]);
    const sidAfter = await api.generations(sid);
    assert.equal(sidAfter.profile, sidBefore.profile);
    assert.equal(sidAfter.householdSources, sidBefore.householdSources + 1);

    // Sid's device still syncs show changes; only its source changes wait.
    const show = await api.push(sid, sidBefore, "show");
    assert.equal(show.applied, true);
    const source = await api.push(sid, sidBefore, "source");
    assert.equal(source.applied, false);
    assert.equal(source.stored, false);
    assert.equal(source.body.resetRequired.householdSources, true);
    assert.equal(source.body.resetRequired.profile, false);
  });
});

test("Delete All My Data raises the profile's generation, and the household list's when shared", async () => {
  await withApp(async (api) => {
    setHouseholdSources(false);
    const profileId = await api.createProfile("Jo");
    const before = await api.generations(profileId);
    await api.deleteAll(profileId);
    const perProfile = await api.generations(profileId);
    assert.equal(perProfile.profile, before.profile + 1);
    assert.equal(perProfile.householdSources, before.householdSources);

    setHouseholdSources(true);
    await api.deleteAll(profileId);
    const shared = await api.generations(profileId);
    assert.equal(shared.profile, perProfile.profile + 1);
    assert.equal(shared.householdSources, perProfile.householdSources + 1);
  });
});

test("a full-backup Replace raises every profile's generation and the household list's", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    const sid = await api.createProfile("Sid");
    const exportResponse = await fetch(`${api.baseUrl}/api/export?type=full`, {
      headers: { "x-profile-id": jo },
    });
    const full = await exportResponse.json();
    const joBefore = await api.generations(jo);
    const sidBefore = await api.generations(sid);

    await api.import(jo, { backup: full, strategy: "replace" });

    const joAfter = await api.generations(jo);
    const sidAfter = await api.generations(sid);
    assert.equal(joAfter.profile, joBefore.profile + 1);
    assert.equal(sidAfter.profile, sidBefore.profile + 1);
    assert.equal(joAfter.householdSources, joBefore.householdSources + 1);
  });
});

test("a merge or recommendations import raises no generation", async () => {
  await withApp(async (api) => {
    const profileId = await api.createProfile("Jo");
    const before = await api.generations(profileId);

    await api.import(profileId, {
      backup: backup("mytv-backup-all", profileId),
      strategy: "additive",
    });
    await api.import(profileId, {
      backup: backup("mytv-backup-all", profileId),
      strategy: "recommendations",
      recommenderName: "Jo",
    });

    assert.deepEqual(await api.generations(profileId), before);
  });
});

test("reading the generations does not mark a device as seen", async () => {
  await withApp(async (api) => {
    const profileId = await api.createProfile("Jo");
    db.prepare(
      "INSERT INTO sync_devices (deviceId, accountId, profileId, name, lastPulledSequence, createdAt, updatedAt, lastSeenAt) VALUES ('phone', 'local', ?, 'phone', 0, 1000, 1000, 1000)",
    ).run(profileId);
    await api.import(profileId, {
      backup: backup("mytv-backup-all", profileId),
      strategy: "replace",
    });

    const response = await fetch(`${api.baseUrl}/api/sync/generations?deviceId=phone`, {
      headers: { "x-profile-id": profileId },
    });

    assert.equal(response.status, 200);
    const seen = db
      .prepare("SELECT lastSeenAt FROM sync_devices WHERE deviceId = 'phone'")
      .get() as {
      lastSeenAt: number;
    };
    assert.equal(seen.lastSeenAt, 1000);
    assert.deepEqual((await response.json()).generations, await api.generations(profileId));
  });
});

// A database file put back from an older copy (docs/sync-scenarios.md
// scenario 15).

/** Puts back the server's runs as a copy taken during run [number] has them. */
function restoreRunsTo(number: number) {
  db.prepare("DELETE FROM server_starts WHERE number > ?").run(number);
  resetServerStartForTesting();
}

test("the generations read gives this run of the server, the same each time", async () => {
  await withApp(async (api) => {
    const profileId = await api.createProfile("Jo");
    const first = await api.checkIn(profileId, {});
    const second = await api.checkIn(profileId, {});
    assert.ok(first.serverStart.number > 0);
    assert.ok(first.serverStart.id);
    assert.deepEqual(second.serverStart, first.serverStart);
  });
});

test("a device that synced during a run the server no longer has marks every profile restored", async () => {
  await withApp(async (api) => {
    setHouseholdSources(true);
    const jo = await api.createProfile("Jo");
    const sid = await api.createProfile("Sid");
    const copied = await api.checkIn(jo, {});
    // The server restarts after the copy, and the device syncs during that run.
    resetServerStartForTesting();
    const seen = await api.checkIn(jo, {});
    assert.equal(seen.serverStart.number, copied.serverStart.number + 1);
    const sidBefore = (await api.checkIn(sid, {})).generations;

    restoreRunsTo(copied.serverStart.number);
    const after = await api.checkIn(jo, {
      profileGeneration: seen.generations.profile,
      start: seen.serverStart,
    });

    // The run after the restore takes the same number, with a new id.
    assert.equal(after.serverStart.number, seen.serverStart.number);
    assert.notEqual(after.serverStart.id, seen.serverStart.id);
    assert.equal(after.generations.profile, seen.generations.profile + 1);
    assert.equal(after.generations.householdSources, seen.generations.householdSources + 1);
    const sidAfter = (await api.checkIn(sid, {})).generations;
    assert.equal(sidAfter.profile, sidBefore.profile + 1);

    // Another device holding the same old run is asked anyway, so nothing
    // is raised again.
    const again = await api.checkIn(sid, {
      profileGeneration: sidBefore.profile,
      start: seen.serverStart,
    });
    assert.deepEqual(again.generations, sidAfter);
  });
});

test("a run numbered past the server's last is lost too", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    const now = await api.checkIn(jo, {});

    const after = await api.checkIn(jo, {
      profileGeneration: now.generations.profile,
      start: { number: now.serverStart.number + 3, id: "gone" },
    });

    assert.equal(after.generations.profile, now.generations.profile + 1);
  });
});

test("a device whose cursor is past the end of the log marks every profile restored", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    const now = await api.checkIn(jo, {});
    await api.push(jo, now.generations, "show");
    const latest = (
      db
        .prepare("SELECT MAX(sequence) AS latest FROM sync_operations WHERE profileId = ?")
        .get(jo) as { latest: number }
    ).latest;

    const within = await api.checkIn(jo, {
      profileGeneration: now.generations.profile,
      cursor: latest,
      start: now.serverStart,
    });
    assert.deepEqual(within.generations, now.generations);

    const past = await api.checkIn(jo, {
      profileGeneration: now.generations.profile,
      cursor: latest + 5,
      start: now.serverStart,
    });
    assert.equal(past.generations.profile, now.generations.profile + 1);
  });
});

test("a run older than those kept says nothing, and the cursor decides", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    for (const number of [1, 2, 3]) {
      db.prepare("INSERT INTO server_starts (number, id) VALUES (?, ?)").run(
        number,
        `run-${number}`,
      );
    }
    const now = await api.checkIn(jo, {});
    assert.equal(now.serverStart.number, 4);
    db.prepare("DELETE FROM server_starts WHERE number < 4").run();

    const old = await api.checkIn(jo, {
      profileGeneration: now.generations.profile,
      cursor: 0,
      start: { number: 2, id: "not-run-2" },
    });
    assert.deepEqual(old.generations, now.generations);

    const oldAndAhead = await api.checkIn(jo, {
      profileGeneration: now.generations.profile,
      cursor: 1_000_000,
      start: { number: 2, id: "not-run-2" },
    });
    assert.equal(oldAndAhead.generations.profile, now.generations.profile + 1);
  });
});

test("a device whose generation already differs raises nothing", async () => {
  await withApp(async (api) => {
    const jo = await api.createProfile("Jo");
    const now = await api.checkIn(jo, {});

    const after = await api.checkIn(jo, {
      profileGeneration: now.generations.profile + 1,
      cursor: 1_000_000,
      start: { number: now.serverStart.number + 1, id: "gone" },
    });

    assert.deepEqual(after.generations, now.generations);
  });
});

test("turning household sources on or off raises the household sources generation", async () => {
  await withApp(async (api) => {
    setHouseholdSources(false);
    const jo = await api.createProfile("Jo");
    insertSource(jo, "Netflix");
    const toggle = async (on: boolean) => {
      const response = await fetch(`${api.baseUrl}/api/account-settings`, {
        method: "PUT",
        headers: { "content-type": "application/json", "x-profile-id": jo },
        body: JSON.stringify({ householdSources: on }),
      });
      assert.equal(response.status, 200, await response.clone().text());
      return (await api.generations(jo)).householdSources;
    };

    const before = (await api.generations(jo)).householdSources;
    const afterOn = await toggle(true);
    const afterOff = await toggle(false);

    assert.ok(afterOn > before);
    assert.ok(afterOff > afterOn);
    // Choosing what is already set rewrites nothing.
    assert.equal(await toggle(false), afterOff);
  });
});
