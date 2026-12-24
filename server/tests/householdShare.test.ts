import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-household-share-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { RECOMMENDATION_SELECT, SHOW_SELECT } = await import("../titles");
const shareRoutes = (await import("../routes/share")).default;
const syncRoutes = (await import("../routes/sync")).default;
const profilesRoutes = (await import("../routes/profiles")).default;

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec(
    "DELETE FROM sync_operations; DELETE FROM shows; DELETE FROM recommendations; DELETE FROM contacts; DELETE FROM profiles; DELETE FROM received_recommendations; DELETE FROM sent_recommendations; DELETE FROM pending_recommendations; DELETE FROM private_profiles; DELETE FROM private_household_users; DELETE FROM sync_devices; DELETE FROM sources;",
  );
  db.exec(`
    INSERT INTO profiles (id, name) VALUES ('alice', 'Alice'), ('bob', 'Bob'), ('carol', 'Carol');
    INSERT INTO shows (id, profileId, title, tmdbId) VALUES
      ('severance', 'alice', 'Severance', 95396),
      ('silo', 'alice', 'Silo', 125988),
      ('slow-horses', 'alice', 'Slow Horses', NULL),
      ('bob-severance', 'bob', 'Severance', 95396);
    INSERT INTO recommendations (id, profileId, title, tmdbId) VALUES
      ('carol-slow-horses', 'carol', 'slow horses', NULL);
  `);
});

async function post(baseUrl: string, path: string, profileId: string, body?: unknown) {
  return fetch(`${baseUrl}${path}`, {
    method: "POST",
    headers: { "content-type": "application/json", "x-profile-id": profileId },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
}

/** The shows a client offers in a send: its own rows, by id. */
function offered(showIds: string[]) {
  return showIds.map((id) =>
    db
      .prepare(
        `SELECT id, title, service, mediaType, tmdbId, posterUrl FROM (${SHOW_SELECT}) WHERE id = ?`,
      )
      .get(id),
  );
}

/** Sends the same shape a device offers for a private profile's shows. */
function deviceShow(id: string, title: string, tmdbId: number | null) {
  return { id, title, service: "Netflix", mediaType: "tv", tmdbId, posterUrl: null };
}

async function register(baseUrl: string, profileId: string, body: Record<string, unknown>) {
  return fetch(`${baseUrl}/api/share/private-profiles/${profileId}`, {
    method: "PUT",
    headers: { "content-type": "application/json", "x-profile-id": profileId },
    body: JSON.stringify({ deviceId: `${profileId}-phone`, ...body }),
  });
}

async function inboxOf(baseUrl: string, profileId: string) {
  const response = await fetch(`${baseUrl}/api/share/inbox`, {
    headers: { "x-profile-id": profileId },
  });
  return (await response.json()) as Array<{
    id: string;
    senderProfileId: string;
    senderName: string;
    shows: Array<{
      title: string;
      service: string | null;
      tmdbId: number | null;
      existing: string | null;
    }>;
  }>;
}

const count = (sql: string) => (db.prepare(sql).get() as { count: number }).count;

test("a household send leaves out what each recipient already has and says who got nothing", async () => {
  const { server, baseUrl } = await startApp([shareRoutes]);
  try {
    // Carol already has Silo waiting in her inbox from an earlier send.
    db.prepare(
      "INSERT INTO pending_recommendations (id, senderProfileId, recipientProfileId, shows) VALUES ('earlier', 'alice', 'carol', ?)",
    ).run(
      JSON.stringify([
        { title: "Silo", service: null, mediaType: "tv", tmdbId: 125988, posterUrl: null },
      ]),
    );

    const shows = offered(["severance", "silo", "slow-horses"]);
    const check = await post(baseUrl, "/api/share/household-check", "alice", {
      shows,
      recipientProfileIds: ["bob", "carol", "alice", "nobody"],
    });
    assert.equal(check.status, 200);
    assert.deepEqual(await check.json(), {
      recipients: [
        // Bob has Severance in his library; Carol has Slow Horses as a
        // recommendation (by title, ignoring case) and Silo waiting.
        { profileId: "bob", has: ["severance"] },
        { profileId: "carol", has: ["silo", "slow-horses"] },
      ],
    });

    const send = await post(baseUrl, "/api/share/send-local", "alice", {
      shows,
      recipientProfileIds: ["bob", "carol"],
    });
    assert.equal(send.status, 200);
    assert.deepEqual(await send.json(), {
      success: true,
      sent: [
        { profileId: "bob", showCount: 2 },
        { profileId: "carol", showCount: 1 },
      ],
      skipped: [],
    });

    const items = await inboxOf(baseUrl, "bob");
    assert.deepEqual(
      items.map((item) => item.shows.map((show) => show.title)),
      [["Silo", "Slow Horses"]],
    );
    // Carol's send carried only Severance, so she was not skipped.
    assert.deepEqual(
      (await inboxOf(baseUrl, "carol"))
        .filter((item) => item.id !== "earlier")
        .map((item) => item.shows.map((show) => show.title)),
      [["Severance"]],
    );

    // Everyone already has everything: nothing is sent, and the result
    // says so.
    const again = await post(baseUrl, "/api/share/send-local", "alice", {
      shows: offered(["severance"]),
      recipientProfileIds: ["bob", "carol"],
    });
    assert.deepEqual(await again.json(), { success: true, sent: [], skipped: ["bob", "carol"] });
    assert.equal(
      (
        db.prepare("SELECT COUNT(*) AS count FROM pending_recommendations").get() as {
          count: number;
        }
      ).count,
      3,
    );
  } finally {
    server.close();
  }
});

test("copying a code records each show to each tagged friend and logs it for devices", async () => {
  const { server, baseUrl } = await startApp([shareRoutes, syncRoutes]);
  try {
    db.exec(`
      INSERT INTO contacts (id, profileId, name, friendProfileId) VALUES
        ('contact-bob', 'alice', 'Bob', 'bob'),
        ('contact-carol', 'alice', 'Carol', 'carol'),
        ('contact-unknown', 'alice', 'Nobody', NULL);
    `);

    const record = await post(baseUrl, "/api/share/sent", "alice", {
      showIds: ["severance", "slow-horses", "bob-severance"],
      contactIds: ["contact-bob", "contact-unknown", "contact-carol", "missing"],
    });
    assert.equal(record.status, 200);
    const { sent } = (await record.json()) as {
      sent: Array<{ friendProfileId: string; tmdbId: number | null; title: string }>;
    };
    // Bob's show is not Alice's, and a contact without a friend profile id
    // cannot be matched later, so neither is recorded.
    assert.deepEqual(
      sent.map(({ friendProfileId, tmdbId, title }) => ({ friendProfileId, tmdbId, title })),
      [
        { friendProfileId: "bob", tmdbId: 95396, title: "Severance" },
        { friendProfileId: "bob", tmdbId: null, title: "Slow Horses" },
        { friendProfileId: "carol", tmdbId: 95396, title: "Severance" },
        { friendProfileId: "carol", tmdbId: null, title: "Slow Horses" },
      ],
    );

    const listed = await fetch(`${baseUrl}/api/share/sent`, {
      headers: { "x-profile-id": "alice" },
    });
    assert.equal(((await listed.json()) as unknown[]).length, 4);

    const operations = db
      .prepare(
        "SELECT entityType, action FROM sync_operations WHERE profileId = 'alice' ORDER BY sequence",
      )
      .all();
    assert.deepEqual(operations, Array(4).fill({ entityType: "sent", action: "create" }));

    const snapshot = await fetch(`${baseUrl}/api/sync/snapshot`, {
      headers: { "x-profile-id": "alice" },
    });
    const { sent: snapshotSent } = (await snapshot.json()) as { sent: unknown[] };
    assert.equal(snapshotSent.length, 4);
  } finally {
    server.close();
  }
});

test("a private profile is registered by identity and listed only as a recipient", async () => {
  const { server, baseUrl } = await startApp([profilesRoutes, shareRoutes, syncRoutes]);
  try {
    const registered = await register(baseUrl, "dana", {
      name: " Dana ",
      color: "2E7D32",
      ownerDeviceName: "Dana's iPhone",
    });
    assert.equal(registered.status, 200);
    // Registering again (each time the device connects) updates it.
    assert.equal((await register(baseUrl, "dana", { name: "Dana B" })).status, 200);
    assert.equal(count("SELECT COUNT(*) AS count FROM private_profiles"), 1);

    // The profile list is for picking a profile, so it stays out of it.
    const profiles = (await (await fetch(`${baseUrl}/api/profiles`)).json()) as Array<{
      id: string;
    }>;
    assert.deepEqual(
      profiles.map((profile) => profile.id),
      ["alice", "bob", "carol"],
    );
    const recipients = (await (
      await fetch(`${baseUrl}/api/share/recipients`, { headers: { "x-profile-id": "alice" } })
    ).json()) as Array<{ id: string; name: string; private: boolean; ownerKind: string }>;
    assert.deepEqual(
      recipients.map(({ id, name, private: isPrivate, ownerKind }) => [
        id,
        name,
        isPrivate,
        ownerKind,
      ]),
      [
        ["bob", "Bob", false, "server"],
        ["carol", "Carol", false, "server"],
        ["dana", "Dana B", true, "device"],
      ],
    );

    // A household profile's id is not private, and its data is still
    // refused by sync like any profile the server does not have.
    assert.equal((await register(baseUrl, "bob", { name: "Bob" })).status, 409);
    const pull = await fetch(`${baseUrl}/api/sync/pull`, { headers: { "x-profile-id": "dana" } });
    assert.equal(pull.status, 404);
  } finally {
    server.close();
  }
});

test("a private profile sends to the household, and the household accepts on the server", async () => {
  const { server, baseUrl } = await startApp([shareRoutes]);
  try {
    // Not registered yet: the server does not know the sender.
    const unknown = await post(baseUrl, "/api/share/send-local", "dana", {
      shows: [deviceShow("d1", "Dark", 70523)],
      recipientProfileIds: ["bob"],
    });
    assert.equal(unknown.status, 404);

    await register(baseUrl, "dana", { name: "Dana" });
    const check = await post(baseUrl, "/api/share/household-check", "dana", {
      shows: [deviceShow("d1", "Dark", 70523), deviceShow("d2", "Severance", 95396)],
      recipientProfileIds: ["bob"],
    });
    assert.deepEqual(await check.json(), { recipients: [{ profileId: "bob", has: ["d2"] }] });
    const send = await post(baseUrl, "/api/share/send-local", "dana", {
      shows: [deviceShow("d1", "Dark", 70523), deviceShow("d2", "Severance", 95396)],
      recipientProfileIds: ["bob"],
    });
    assert.deepEqual(await send.json(), {
      success: true,
      sent: [{ profileId: "bob", showCount: 1 }],
      skipped: [],
    });

    const [item] = await inboxOf(baseUrl, "bob");
    assert.equal(item.senderName, "Dana");
    const accept = await post(baseUrl, `/api/share/inbox/${item.id}/accept`, "bob");
    assert.equal(accept.status, 200);
    assert.deepEqual(
      db
        .prepare(
          `SELECT r.title, rr.name AS recommender, r.service FROM recommendations r
           JOIN recommenders rr ON rr.parentId = r.id WHERE r.profileId = 'bob'`,
        )
        .all(),
      [{ title: "Dark", recommender: "Dana", service: "Netflix" }],
    );
  } finally {
    server.close();
  }
});

// The sender chooses each poster address, and every device of the recipient's would load it.
test("an accepted send keeps only poster addresses MyTV loads", async () => {
  const { server, baseUrl } = await startApp([shareRoutes]);
  try {
    const tmdbPoster = "https://image.tmdb.org/t/p/w500/dark.jpg";
    await register(baseUrl, "dana", { name: "Dana" });
    await post(baseUrl, "/api/share/send-local", "dana", {
      shows: [
        { ...deviceShow("d1", "Dark", 70523), posterUrl: tmdbPoster },
        { ...deviceShow("d2", "Andor", 83867), posterUrl: "http://192.168.1.1/admin" },
      ],
      recipientProfileIds: ["bob"],
    });
    const [item] = await inboxOf(baseUrl, "bob");
    const accept = await post(baseUrl, `/api/share/inbox/${item.id}/accept`, "bob");
    assert.equal(accept.status, 200);
    assert.deepEqual(
      db
        .prepare(
          `SELECT title, posterUrl FROM (${RECOMMENDATION_SELECT}) WHERE profileId = 'bob' ORDER BY title`,
        )
        .all(),
      [
        { title: "Andor", posterUrl: null },
        { title: "Dark", posterUrl: tmdbPoster },
      ],
    );
  } finally {
    server.close();
  }
});

test("a movie is not the TV show with its TMDB id or title", async () => {
  const { server, baseUrl } = await startApp([shareRoutes]);
  try {
    const movie = (id: string, title: string, tmdbId: number | null) => ({
      id,
      title,
      service: null,
      mediaType: "movie",
      tmdbId,
      posterUrl: null,
    });
    const check = await post(baseUrl, "/api/share/household-check", "alice", {
      // Bob has the series with TMDB TV id 95396, and Carol a TV
      // recommendation called Slow Horses.
      shows: [movie("heat", "Heat", 95396), movie("slow-horses-film", "Slow Horses", null)],
      recipientProfileIds: ["bob", "carol"],
    });
    assert.equal(check.status, 200);
    assert.deepEqual(await check.json(), {
      recipients: [
        { profileId: "bob", has: [] },
        { profileId: "carol", has: [] },
      ],
    });

    const unreadable = await post(baseUrl, "/api/share/household-check", "alice", {
      shows: [{ ...movie("heat", "Heat", 1), mediaType: "person" }],
      recipientProfileIds: ["bob"],
    });
    assert.equal(unreadable.status, 400);
  } finally {
    server.close();
  }
});

test("a send to a private profile is accepted on its device, then reported received", async () => {
  const { server, baseUrl } = await startApp([shareRoutes]);
  try {
    await register(baseUrl, "dana", { name: "Dana" });
    const send = await post(baseUrl, "/api/share/send-local", "alice", {
      shows: offered(["severance", "silo"]),
      recipientProfileIds: ["dana"],
    });
    assert.equal(send.status, 200);

    // The device imports from what the inbox carries, so it has the whole
    // show; the server knows nothing of a private profile's lists.
    const [item] = await inboxOf(baseUrl, "dana");
    assert.equal(item.senderProfileId, "alice");
    assert.deepEqual(item.shows, [
      {
        title: "Severance",
        service: null,
        mediaType: "tv",
        tmdbId: 95396,
        posterUrl: null,
        existing: null,
      },
      {
        title: "Silo",
        service: null,
        mediaType: "tv",
        tmdbId: 125988,
        posterUrl: null,
        existing: null,
      },
    ]);

    // A waiting send is all the server can see a private profile has.
    const again = await post(baseUrl, "/api/share/household-check", "alice", {
      shows: offered(["severance", "slow-horses"]),
      recipientProfileIds: ["dana"],
    });
    assert.deepEqual(await again.json(), {
      recipients: [{ profileId: "dana", has: ["severance"] }],
    });

    // Accepting on the server would store its data here, so it is refused.
    assert.equal((await post(baseUrl, `/api/share/inbox/${item.id}/accept`, "dana")).status, 409);
    assert.equal(
      count("SELECT COUNT(*) AS count FROM recommendations WHERE profileId = 'dana'"),
      0,
    );
    // Only a private profile reports a send received.
    assert.equal(
      (await post(baseUrl, `/api/share/inbox/${item.id}/received`, "alice")).status,
      400,
    );

    const received = await post(baseUrl, `/api/share/inbox/${item.id}/received`, "dana");
    assert.equal(received.status, 200);
    assert.deepEqual(await inboxOf(baseUrl, "dana"), []);
    // Repeating it after a lost response finds it gone.
    assert.equal((await post(baseUrl, `/api/share/inbox/${item.id}/received`, "dana")).status, 404);
  } finally {
    server.close();
  }
});

test("removing a private profile's registration removes the sends waiting to and from it", async () => {
  const { server, baseUrl } = await startApp([shareRoutes]);
  try {
    await register(baseUrl, "dana", { name: "Dana" });
    await post(baseUrl, "/api/share/send-local", "alice", {
      shows: offered(["severance"]),
      recipientProfileIds: ["dana"],
    });
    await post(baseUrl, "/api/share/send-local", "dana", {
      shows: [deviceShow("d1", "Dark", 70523)],
      recipientProfileIds: ["bob"],
    });
    await post(baseUrl, "/api/share/send-local", "alice", {
      shows: offered(["silo"]),
      recipientProfileIds: ["bob"],
    });

    const remove = () =>
      fetch(`${baseUrl}/api/share/private-profiles/dana`, {
        method: "DELETE",
        headers: { "x-profile-id": "alice" },
      });
    assert.equal((await remove()).status, 200);
    assert.equal(count("SELECT COUNT(*) AS count FROM private_profiles"), 0);
    assert.deepEqual(
      db.prepare("SELECT senderProfileId, recipientProfileId FROM pending_recommendations").all(),
      [{ senderProfileId: "alice", recipientProfileId: "bob" }],
    );
    assert.equal((await remove()).status, 404);
  } finally {
    server.close();
  }
});

test("a private profile that joins the household keeps its waiting sends", async () => {
  const { server, baseUrl } = await startApp([shareRoutes, syncRoutes]);
  try {
    await register(baseUrl, "dana", { name: "Dana" });
    await post(baseUrl, "/api/share/send-local", "alice", {
      shows: offered(["severance"]),
      recipientProfileIds: ["dana"],
    });

    const join = await fetch(`${baseUrl}/api/sync/profiles`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-profile-id": "dana" },
      body: JSON.stringify({
        deviceId: "dana-phone",
        profile: { id: "dana", name: "Dana", ownerKind: "device" },
        operations: [],
      }),
    });
    assert.equal(join.status, 200, await join.clone().text());
    assert.equal(count("SELECT COUNT(*) AS count FROM private_profiles"), 0);

    // Now a household profile, it accepts on the server.
    const [item] = await inboxOf(baseUrl, "dana");
    assert.equal((await post(baseUrl, `/api/share/inbox/${item.id}/accept`, "dana")).status, 200);
    assert.equal(
      count("SELECT COUNT(*) AS count FROM recommendations WHERE profileId = 'dana'"),
      1,
    );
  } finally {
    server.close();
  }
});

test("a profile taken local keeps only its identity and its waiting sends", async () => {
  const { server, baseUrl } = await startApp([shareRoutes, syncRoutes]);
  try {
    db.exec(`
      INSERT INTO profiles (id, name, initials, color, ownerKind, ownerDeviceId, ownerDeviceName, useHouseholdSources)
        VALUES ('dana', 'Dana', 'DN', '2563eb', 'device', 'dana-phone', 'Pixel', 1);
      INSERT INTO shows (id, profileId, title) VALUES ('dana-show', 'dana', 'Andor');
      INSERT INTO sources (id, profileId, name, type, isActive, updatedAt)
        VALUES ('household-netflix', '__household__', 'Netflix', 'streaming', 1, 1);
    `);
    await post(baseUrl, "/api/share/send-local", "alice", {
      shows: offered(["severance"]),
      recipientProfileIds: ["dana"],
    });
    const takeLocal = (deviceId: string) =>
      post(baseUrl, "/api/sync/take-local", "dana", { deviceId });

    // Only the device it belongs to.
    assert.equal((await takeLocal("tablet")).status, 403);
    assert.equal(count("SELECT COUNT(*) AS count FROM shows WHERE profileId = 'dana'"), 1);

    const taken = await takeLocal("dana-phone");
    assert.equal(taken.status, 200, await taken.clone().text());
    assert.equal(count("SELECT COUNT(*) AS count FROM profiles WHERE id = 'dana'"), 0);
    assert.equal(count("SELECT COUNT(*) AS count FROM shows WHERE profileId = 'dana'"), 0);
    assert.deepEqual(
      db.prepare("SELECT name, initials, color, ownerDeviceName FROM private_profiles").get(),
      { name: "Dana", initials: "DN", color: "2563eb", ownerDeviceName: "Pixel" },
    );
    // Its waiting send is still listed for it, from the registration.
    assert.equal((await inboxOf(baseUrl, "dana")).length, 1);
    // It goes on using the household list, as its last user, so the list stays.
    assert.deepEqual(db.prepare("SELECT * FROM private_household_users").all(), [
      { privateProfileId: "dana", deviceId: "dana-phone" },
    ]);
    assert.equal(
      count("SELECT COUNT(*) AS count FROM sources WHERE profileId = '__household__'"),
      1,
    );

    // Another device's sync is told it was taken local, not just gone.
    const pull = (profileId: string) =>
      fetch(`${baseUrl}/api/sync/pull?deviceId=tablet`, {
        headers: { "x-profile-id": profileId },
      });
    const refused = await pull("dana");
    assert.equal(refused.status, 404);
    assert.deepEqual(await refused.json(), {
      error: "This profile isn't on this server.",
      profileNotFound: true,
      takenLocal: true,
      takenLocalBy: "dana-phone",
    });
    assert.equal((await (await pull("zed")).json()).takenLocal, false);
  } finally {
    server.close();
  }
});

test("a profile made in the web app is never taken local", async () => {
  const { server, baseUrl } = await startApp([syncRoutes]);
  try {
    const taken = await post(baseUrl, "/api/sync/take-local", "alice", { deviceId: "phone" });
    assert.equal(taken.status, 403);
    assert.equal(count("SELECT COUNT(*) AS count FROM profiles WHERE id = 'alice'"), 1);
    assert.equal(count("SELECT COUNT(*) AS count FROM private_profiles"), 0);
  } finally {
    server.close();
  }
});

test("the web app gives a profile to a device that syncs it, which alone can take it local", async () => {
  const { server, baseUrl } = await startApp([shareRoutes, syncRoutes, profilesRoutes]);
  try {
    const request = (method: string, path: string, body?: unknown) =>
      fetch(`${baseUrl}${path}`, {
        method,
        headers: { "content-type": "application/json" },
        body: body === undefined ? undefined : JSON.stringify(body),
      });
    const giveTo = (deviceId: string | null) =>
      request("PUT", "/api/profiles/alice/owner", { deviceId });
    const owner = () =>
      db
        .prepare(
          "SELECT ownerKind, ownerDeviceId, ownerDeviceName FROM profiles WHERE id = 'alice'",
        )
        .get();
    for (const [deviceId, name] of [
      ["old-phone", "Pixel"],
      ["new-phone", "iPhone"],
    ]) {
      await post(baseUrl, "/api/sync/devices", "alice", { deviceId, name });
    }
    const devices = (await (await request("GET", "/api/profiles/alice/devices")).json()) as Array<{
      deviceId: string;
    }>;
    assert.deepEqual(devices.map((d) => d.deviceId).sort(), ["new-phone", "old-phone"]);

    // Only a device the server has a record of for the profile.
    assert.equal((await giveTo("stranger")).status, 400);
    assert.equal((await request("PUT", "/api/profiles/alice/owner", {})).status, 400);
    assert.equal(
      (await request("PUT", "/api/profiles/nobody/owner", { deviceId: null })).status,
      404,
    );
    assert.deepEqual(owner(), { ownerKind: "server", ownerDeviceId: null, ownerDeviceName: null });

    assert.equal((await giveTo("old-phone")).status, 200);
    // Back to unowned, then on to the new phone.
    assert.equal((await giveTo(null)).status, 200);
    assert.deepEqual(owner(), { ownerKind: "server", ownerDeviceId: null, ownerDeviceName: null });
    const given = await giveTo("new-phone");
    assert.equal(given.status, 200);
    assert.equal(((await given.json()) as { ownerDeviceId: string }).ownerDeviceId, "new-phone");
    assert.deepEqual(owner(), {
      ownerKind: "device",
      ownerDeviceId: "new-phone",
      ownerDeviceName: "iPhone",
    });

    // The owner's new name comes with its sync; another device's does not count.
    await post(baseUrl, "/api/sync/devices", "alice", { deviceId: "old-phone", name: "Old" });
    await post(baseUrl, "/api/sync/devices", "alice", { deviceId: "new-phone", name: "Den" });
    assert.deepEqual(owner(), {
      ownerKind: "device",
      ownerDeviceId: "new-phone",
      ownerDeviceName: "Den",
    });

    const takeLocal = (deviceId: string) =>
      post(baseUrl, "/api/sync/take-local", "alice", { deviceId });
    // The device it belonged to before cannot.
    assert.equal((await takeLocal("old-phone")).status, 403);
    assert.equal((await takeLocal("new-phone")).status, 200);
    // The registration says who took it local, and keeps that when the
    // device registers the profile again.
    await register(baseUrl, "alice", { name: "Alice", ownerDeviceName: "iPhone" });
    assert.deepEqual(
      db.prepare("SELECT takenLocalBy FROM private_profiles WHERE id = 'alice'").get(),
      { takenLocalBy: "new-phone" },
    );
    const refused = await fetch(`${baseUrl}/api/sync/pull?deviceId=old-phone`, {
      headers: { "x-profile-id": "alice" },
    });
    assert.equal(((await refused.json()) as { takenLocalBy: string }).takenLocalBy, "new-phone");
  } finally {
    server.close();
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

  return { server, baseUrl: `http://127.0.0.1:${address.port}` };
}
