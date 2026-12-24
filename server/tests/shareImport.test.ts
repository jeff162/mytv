import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-share-import-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const shareRoutes = (await import("../routes/share")).default;
const { buildShareCode, shareMessage } = await import("../services/share");
const { classifyIncomingShow, readIncomingShows } = await import("../services/shareImport");

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

interface Title {
  title?: string;
  mediaType?: "tv" | "movie";
  tmdbId?: number;
}
interface Case {
  id: string;
  library?: Array<Title & { isArchived?: boolean }>;
  recommendations?: Title[];
  received?: Array<Title & { fromOtherFriend?: boolean }>;
  code: Title[];
  expected: {
    kinds: Array<"new" | "receivedBefore" | "duplicate">;
    imported: number;
    recommendations: Array<{ title: string; mediaType: string }>;
  };
}

const fixture = JSON.parse(
  fs.readFileSync(new URL("../../test/fixtures/share-import.json", import.meta.url), "utf8"),
) as { cases: Case[] };

const SENDER = "friend-alice";
const OTHER_FRIEND = "friend-sid";

for (const c of fixture.cases) {
  test(`share import: ${c.id}`, async () => {
    const profileId = `profile-${c.id}`;
    seed(profileId, c);
    const code = buildShareCode(SENDER, {
      senderName: "Alice",
      shows: c.code.map((show) => ({ ...show, title: show.title! })),
      timestamp: 0,
    });

    const shows = readIncomingShows(code.shows);
    assert.ok(shows);
    assert.deepEqual(
      shows.map((show) => classifyIncomingShow(profileId, SENDER, show)),
      c.expected.kinds,
    );

    await withApp(async (send) => {
      const count = (kind: string) => c.expected.kinds.filter((k) => k === kind).length;
      const preview = await send(profileId, shareMessage(code), true);
      assert.deepEqual(
        [preview.newCount, preview.receivedBeforeCount, preview.duplicateCount],
        [count("new"), count("receivedBefore"), count("duplicate")],
      );
      const imported = await send(profileId, shareMessage(code), false);
      assert.equal(imported.count, c.expected.imported);
    });
    assert.deepEqual(
      (
        db
          .prepare("SELECT title, mediaType FROM recommendations WHERE profileId = ?")
          .all(profileId) as Array<{ title: string; mediaType: string }>
      ).sort((a, b) =>
        a.title === b.title ? (a.mediaType < b.mediaType ? -1 : 1) : a.title < b.title ? -1 : 1,
      ),
      c.expected.recommendations,
    );
  });
}

function seed(profileId: string, c: Case) {
  db.prepare("INSERT INTO profiles (id, name) VALUES (?, 'Pat')").run(profileId);
  const contact = db.prepare(
    "INSERT INTO contacts (id, profileId, name, friendProfileId) VALUES (?, ?, ?, ?)",
  );
  contact.run(`${profileId}-alice`, profileId, "Alice", SENDER);
  contact.run(`${profileId}-sid`, profileId, "Sid", OTHER_FRIEND);
  (c.library ?? []).forEach((show, i) =>
    db
      .prepare(
        "INSERT INTO shows (id, profileId, title, mediaType, tmdbId, isArchived) VALUES (?, ?, ?, ?, ?, ?)",
      )
      .run(
        `${profileId}-show-${i}`,
        profileId,
        show.title,
        show.mediaType ?? "tv",
        show.tmdbId ?? null,
        show.isArchived ? 1 : 0,
      ),
  );
  (c.recommendations ?? []).forEach((rec, i) =>
    db
      .prepare(
        "INSERT INTO recommendations (id, profileId, title, mediaType, tmdbId) VALUES (?, ?, ?, ?, ?)",
      )
      .run(
        `${profileId}-rec-${i}`,
        profileId,
        rec.title,
        rec.mediaType ?? "tv",
        rec.tmdbId ?? null,
      ),
  );
  (c.received ?? []).forEach((row, i) =>
    db
      .prepare(
        "INSERT INTO received_recommendations (id, profileId, mediaType, tmdbId, contactId, friendProfileId, title) VALUES (?, ?, ?, ?, ?, ?, ?)",
      )
      .run(
        `${profileId}-received-${i}`,
        profileId,
        row.mediaType ?? "tv",
        row.tmdbId ?? null,
        row.fromOtherFriend ? `${profileId}-sid` : `${profileId}-alice`,
        row.fromOtherFriend ? OTHER_FRIEND : SENDER,
        row.title ?? null,
      ),
  );
}

async function withApp(
  run: (
    send: (profileId: string, payload: string, dryRun: boolean) => Promise<Record<string, any>>,
  ) => Promise<void>,
) {
  const app = express();
  app.use(express.json());
  app.use(shareRoutes);
  const server = await new Promise<import("node:http").Server>((resolve) => {
    const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
  });
  try {
    const { port } = server.address() as import("node:net").AddressInfo;
    await run(async (profileId, payload, dryRun) => {
      const response = await fetch(`http://127.0.0.1:${port}/api/share/import`, {
        method: "POST",
        headers: { "content-type": "application/json", "x-profile-id": profileId },
        body: JSON.stringify({ payload, dryRun }),
      });
      assert.equal(response.status, 200, await response.clone().text());
      return (await response.json()) as Record<string, any>;
    });
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
}
