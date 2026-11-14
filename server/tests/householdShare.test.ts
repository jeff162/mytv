import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-household-share-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const shareRoutes = (await import("../routes/share")).default;
const syncRoutes = (await import("../routes/sync")).default;

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec(
    "DELETE FROM sync_operations; DELETE FROM shows; DELETE FROM recommendations; DELETE FROM contacts; DELETE FROM profiles; DELETE FROM received_recommendations; DELETE FROM sent_recommendations; DELETE FROM pending_recommendations;",
  );
  db.exec(`
    INSERT INTO profiles (id, name, shareSecret) VALUES
      ('alice', 'Alice', 'ALICEKEY'), ('bob', 'Bob', 'BOBKEY12'), ('carol', 'Carol', 'CAROLKEY');
    INSERT INTO shows (id, userId, profileId, title, tmdbId) VALUES
      ('severance', 'local', 'alice', 'Severance', 95396),
      ('silo', 'local', 'alice', 'Silo', 125988),
      ('slow-horses', 'local', 'alice', 'Slow Horses', NULL),
      ('bob-severance', 'local', 'bob', 'Severance', 95396);
    INSERT INTO recommendations (id, userId, profileId, title, tmdbId) VALUES
      ('carol-slow-horses', 'local', 'carol', 'slow horses', NULL);
  `);
});

async function post(baseUrl: string, path: string, profileId: string, body: unknown) {
  return fetch(`${baseUrl}${path}`, {
    method: "POST",
    headers: { "content-type": "application/json", "x-profile-id": profileId },
    body: JSON.stringify(body),
  });
}

test("a household send leaves out what each recipient already has and says who got nothing", async () => {
  const { server, baseUrl } = await startApp([shareRoutes]);
  try {
    // Carol already has Silo waiting in her inbox from an earlier send.
    db.prepare(
      "INSERT INTO pending_recommendations (id, senderProfileId, recipientProfileId, recommendationIds) VALUES ('earlier', 'alice', 'carol', ?)",
    ).run(JSON.stringify(["silo"]));

    const showIds = ["severance", "silo", "slow-horses"];
    const check = await post(baseUrl, "/api/share/household-check", "alice", {
      showIds,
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
      showIds,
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

    const inbox = await fetch(`${baseUrl}/api/share/inbox`, {
      headers: { "x-profile-id": "bob" },
    });
    const items = (await inbox.json()) as Array<{ shows: Array<{ id: string }> }>;
    assert.deepEqual(
      items.map((item) => item.shows.map((show) => show.id)),
      [["silo", "slow-horses"]],
    );
    // Carol's send carried only Severance, so she was not skipped.
    assert.deepEqual(
      db
        .prepare(
          "SELECT recommendationIds FROM pending_recommendations WHERE recipientProfileId = 'carol' AND id != 'earlier'",
        )
        .all(),
      [{ recommendationIds: JSON.stringify(["severance"]) }],
    );

    // Everyone already has everything: nothing is sent, and the result
    // says so.
    const again = await post(baseUrl, "/api/share/send-local", "alice", {
      showIds: ["severance"],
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
      INSERT INTO contacts (id, userId, profileId, name, friendProfileId, secret) VALUES
        ('contact-bob', 'local', 'alice', 'Bob', 'bob', 'BOBKEY12'),
        ('contact-carol', 'local', 'alice', 'Carol', 'carol', 'CAROLKEY'),
        ('contact-unknown', 'local', 'alice', 'Nobody', NULL, NULL);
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
