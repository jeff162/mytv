import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

// Each web app write route changes its rows and logs the change for devices
// (recordServerSyncOperation) in one transaction. Logging is made to fail
// here, and every route must then leave the database as it was: a change
// committed without its log entry never reaches devices, and a delete
// without one leaves them the row.

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-route-atomicity-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { buildApi } = await import("../api");
const { API_PROTOCOL_HEADER, API_PROTOCOL_VERSION } = await import("../../src/lib/protocol");

const PROFILE = "profile-atomic";

const app = express();
app.use(buildApi());
const server = await new Promise<import("node:http").Server>((resolve) => {
  const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
});
const baseUrl = `http://127.0.0.1:${(server.address() as import("node:net").AddressInfo).port}`;

test.after(async () => {
  await new Promise<void>((resolve) => server.close(() => resolve()));
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

function send(method: string, route: string, body?: unknown): Promise<Response> {
  return fetch(`${baseUrl}${route}`, {
    method,
    headers: {
      "content-type": "application/json",
      "x-profile-id": PROFILE,
      [API_PROTOCOL_HEADER]: String(API_PROTOCOL_VERSION),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
}

async function sent(method: string, route: string, body?: unknown) {
  const response = await send(method, route, body);
  assert.equal(response.status, 200, `${method} ${route}: ${await response.clone().text()}`);
}

// Every table, so one a route starts writing to is covered without being
// listed here.
function everyRow(): Record<string, string[]> {
  const tables = db
    .prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
    .all() as Array<{ name: string }>;
  return Object.fromEntries(
    tables.map(({ name }) => [
      name,
      db
        .prepare(`SELECT * FROM "${name}"`)
        .all()
        .map((row) => JSON.stringify(row))
        .sort(),
    ]),
  );
}

test("a write route whose log entry fails changes nothing", async () => {
  await sent("POST", "/api/profiles", { id: PROFILE, name: "Atomic" });
  await sent("POST", "/api/shows", {
    id: "show-1",
    title: "Show",
    service: "Netflix",
    mediaType: "tv",
    currentSeason: 1,
    currentEpisode: 1,
    status: "watching",
  });
  await sent("POST", "/api/contacts", { id: "contact-1", name: "Pat" });
  await sent("POST", "/api/recommendations", { id: "rec-1", title: "Rec", mediaType: "tv" });
  await sent("PUT", "/api/recommenders/recommendation/rec-1", {
    recommenders: [{ contactId: "contact-1", name: "Pat" }],
  });
  await sent("POST", "/api/sources", { id: "source-1", name: "Netflix", type: "streaming" });

  db.exec(
    "CREATE TEMP TRIGGER refuse_log BEFORE INSERT ON sync_operations BEGIN SELECT RAISE(ABORT, 'log refused'); END;",
  );
  try {
    const before = everyRow();
    for (const [method, route, body] of [
      ["POST", "/api/shows", { id: "show-2", title: "New", mediaType: "tv" }],
      ["PATCH", "/api/shows/show-1", { comments: "edited" }],
      ["DELETE", "/api/shows/show-1"],
      ["POST", "/api/contacts", { id: "contact-2", name: "New" }],
      ["PATCH", "/api/contacts/contact-1", { name: "Renamed" }],
      ["DELETE", "/api/contacts/contact-1"],
      ["POST", "/api/recommendations", { id: "rec-2", title: "New", mediaType: "tv" }],
      ["PATCH", "/api/recommendations/rec-1", { notes: "edited" }],
      ["DELETE", "/api/recommendations/rec-1"],
      ["POST", "/api/recommendations/rec-1/accept", { id: "show-3", service: "Netflix" }],
      ["POST", "/api/sources", { id: "source-2", name: "Hulu", type: "streaming" }],
      ["PATCH", "/api/sources/source-1", { name: "Renamed" }],
      ["DELETE", "/api/sources/source-1"],
      ["PATCH", `/api/profiles/${PROFILE}`, { name: "Renamed" }],
    ] as const) {
      const response = await send(method, route, body);
      const what = `${method} ${route}`;
      assert.equal(response.status, 500, what);
      // A broken constraint would only fail again, so a replay drops it.
      assert.equal(((await response.json()) as { retry: boolean }).retry, false, what);
      assert.deepEqual(everyRow(), before, what);
    }
  } finally {
    db.exec("DROP TRIGGER refuse_log");
  }
});

test("a share code import the database fails is not blamed on the code", async (t) => {
  t.mock.method(console, "error", () => {});
  const { buildShareCode } = await import("../services/share");
  await sent("POST", "/api/contacts", {
    id: "contact-share",
    name: "Sid",
    friendProfileId: "friend-share",
  });
  const payload = buildShareCode("friend-share", {
    senderName: "Sid",
    shows: [{ title: "Fjord", service: null, mediaType: "tv", tmdbId: null, posterUrl: null }],
    timestamp: 1,
  });
  db.exec(
    "CREATE TEMP TRIGGER refuse_import BEFORE INSERT ON recommendations BEGIN SELECT RAISE(ABORT, 'insert refused'); END;",
  );
  try {
    const response = await send("POST", "/api/share/import", { payload });
    assert.equal(response.status, 500);
    assert.doesNotMatch(await response.text(), /bundle|insert refused/);
  } finally {
    db.exec("DROP TRIGGER refuse_import");
  }
});

// Only a failure that may pass keeps a change to send again: one that would
// fail every time would hold up everything queued behind it for good.
test("only a failure of the database's own is one to send again", async () => {
  const { isTransientDatabaseError } = await import("../db");
  const { default: Database } = await import("better-sqlite3");
  const failure = (run: () => unknown) => {
    try {
      run();
    } catch (error) {
      return error;
    }
    assert.fail("expected the statement to fail");
  };

  // A bug in the statement, and a broken constraint.
  assert.equal(
    isTransientDatabaseError(failure(() => db.prepare("SELECT nope FROM shows"))),
    false,
  );
  assert.equal(
    isTransientDatabaseError(
      failure(() => db.prepare("INSERT INTO profiles (id, name) VALUES (?, 'Twin')").run(PROFILE)),
    ),
    false,
  );
  assert.equal(isTransientDatabaseError(new Error("not the database")), false);

  // Another connection holding the write lock.
  const other = new Database(process.env.DB_NAME!);
  other.pragma("busy_timeout = 0");
  db.exec("BEGIN IMMEDIATE");
  try {
    const busy = failure(() => other.exec("BEGIN IMMEDIATE"));
    assert.equal(isTransientDatabaseError(busy), true, String(busy));
  } finally {
    db.exec("ROLLBACK");
    other.close();
  }
  assert.equal(isTransientDatabaseError({ code: "SQLITE_IOERR_WRITE" }), true);
});
