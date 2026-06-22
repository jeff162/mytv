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

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec("DELETE FROM recommendations; DELETE FROM contacts;");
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
    const created = await createResponse.json() as { id: string };

    const patchResponse = await fetch(`${baseUrl}/api/recommendations/${created.id}`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        recommender: "Updated recommender",
        notes: null,
      }),
    });
    assert.equal(patchResponse.status, 200);

    const row = db.prepare("SELECT * FROM recommendations WHERE id = ?").get(created.id) as Record<string, unknown> | undefined;
    assert.ok(row);
    assert.equal(row?.title, "Original title");
    assert.equal(row?.recommender, "Updated recommender");
    assert.equal(row?.notes, null);
    assert.equal(row?.service, "Original service");
    assert.equal(row?.tmdbId, 101);
    assert.equal(row?.posterUrl, "/poster-old.jpg");
  } finally {
    await new Promise<void>((resolve, reject) => server.close((error) => error ? reject(error) : resolve()));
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
    const created = await createResponse.json() as { id: string };

    const patchResponse = await fetch(`${baseUrl}/api/contacts/${created.id}`, {
      method: "PATCH",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        name: "Updated contact",
        friendProfileId: null,
      }),
    });
    assert.equal(patchResponse.status, 200);

    const row = db.prepare("SELECT * FROM contacts WHERE id = ?").get(created.id) as Record<string, unknown> | undefined;
    assert.ok(row);
    assert.equal(row?.name, "Updated contact");
    assert.equal(row?.friendProfileId, null);
    assert.equal(row?.secret, "secret-original");
  } finally {
    await new Promise<void>((resolve, reject) => server.close((error) => error ? reject(error) : resolve()));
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