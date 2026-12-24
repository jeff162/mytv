import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-show-rating-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const showsRoutes = (await import("../routes/shows")).default;
const syncRoutes = (await import("../routes/sync")).default;

db.prepare("INSERT INTO profiles (id, name) VALUES ('pat', 'Pat')").run();

// Every request acts as "pat" unless it names another profile.
function fetchAsProfile(url: string, init: RequestInit = {}) {
  return fetch(url, {
    ...init,
    headers: { "x-profile-id": "pat", ...(init.headers as Record<string, string>) },
  });
}
const count = (sql: string) => (db.prepare(sql).get() as { n: number }).n;

// Every entry point refuses a rating the dialog cannot show.
test("routes and sync push refuse a rating outside 0 to 3", async () => {
  const { server, baseUrl } = await startApp([showsRoutes, syncRoutes]);
  try {
    const json = { "content-type": "application/json" };
    const refusedCreate = await fetchAsProfile(`${baseUrl}/api/shows`, {
      method: "POST",
      headers: json,
      body: JSON.stringify({ title: "Too good", rating: 5 }),
    });
    assert.equal(refusedCreate.status, 400);
    assert.equal(count("SELECT COUNT(*) AS n FROM shows WHERE title = 'Too good'"), 0);

    const created = (await (
      await fetchAsProfile(`${baseUrl}/api/shows`, {
        method: "POST",
        headers: json,
        body: JSON.stringify({ title: "Severance", rating: 3 }),
      })
    ).json()) as { id: string };
    const rating = () =>
      (db.prepare("SELECT rating FROM shows WHERE id = ?").get(created.id) as { rating: number })
        .rating;

    for (const bad of [4, -1, 2.5, "2"]) {
      const patched = await fetchAsProfile(`${baseUrl}/api/shows/${created.id}`, {
        method: "PATCH",
        headers: json,
        body: JSON.stringify({ rating: bad }),
      });
      assert.equal(patched.status, 400, `PATCH rating ${JSON.stringify(bad)}`);
    }
    assert.equal(rating(), 3);

    // Clearing is allowed, as 0 or null.
    for (const cleared of [0, null]) {
      const patched = await fetchAsProfile(`${baseUrl}/api/shows/${created.id}`, {
        method: "PATCH",
        headers: json,
        body: JSON.stringify({ rating: cleared }),
      });
      assert.equal(patched.status, 200);
      assert.equal(rating(), cleared);
    }

    const push = await fetchAsProfile(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: json,
      body: JSON.stringify({
        deviceId: "phone-1",
        cursor: 0,
        operations: [
          {
            operationId: "op-bad-rating",
            deviceId: "phone-1",
            profileId: "pat",
            entityType: "show",
            entityId: created.id,
            action: "update",
            payload: { id: created.id, rating: 5, updatedAt: Date.now() },
            createdAt: Date.now(),
          },
        ],
      }),
    });
    const body = (await push.json()) as { errors: Array<{ operationId: string }> };
    assert.deepEqual(
      body.errors.map((error) => error.operationId),
      ["op-bad-rating"],
    );
    assert.equal(rating(), null);
    // Refused, not logged, so no other device pulls it.
    assert.equal(
      count("SELECT COUNT(*) AS n FROM sync_operations WHERE operationId = 'op-bad-rating'"),
      0,
    );
  } finally {
    server.close();
  }
});

test("Suggest to others is stored from the web and from a device, and synced as a flag", async () => {
  const { server, baseUrl } = await startApp([showsRoutes, syncRoutes]);
  try {
    const json = { "content-type": "application/json" };
    const created = (await (
      await fetchAsProfile(`${baseUrl}/api/shows`, {
        method: "POST",
        headers: json,
        body: JSON.stringify({ title: "Silo" }),
      })
    ).json()) as { id: string };
    const flag = () =>
      (
        db.prepare("SELECT suggestToOthers FROM shows WHERE id = ?").get(created.id) as {
          suggestToOthers: number;
        }
      ).suggestToOthers;
    assert.equal(flag(), 0);

    const patched = await fetchAsProfile(`${baseUrl}/api/shows/${created.id}`, {
      method: "PATCH",
      headers: json,
      body: JSON.stringify({ suggestToOthers: 1 }),
    });
    assert.equal(patched.status, 200);
    assert.equal(flag(), 1);
    const logged = db
      .prepare(
        "SELECT payload FROM sync_operations WHERE entityId = ? ORDER BY sequence DESC LIMIT 1",
      )
      .get(created.id) as { payload: string };
    assert.equal(JSON.parse(logged.payload).suggestToOthers, true);

    const push = await fetchAsProfile(`${baseUrl}/api/sync/push`, {
      method: "POST",
      headers: json,
      body: JSON.stringify({
        deviceId: "phone-1",
        cursor: 0,
        operations: [
          {
            operationId: "op-unsuggest",
            deviceId: "phone-1",
            profileId: "pat",
            entityType: "show",
            entityId: created.id,
            action: "update",
            payload: { id: created.id, suggestToOthers: false, updatedAt: Date.now() + 1000 },
            createdAt: Date.now() + 1000,
          },
        ],
      }),
    });
    assert.equal(push.status, 200);
    assert.equal(flag(), 0);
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
