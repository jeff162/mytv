import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

// Every route that acts as a profile refuses a request that names none, or
// names one the server does not have, before it changes anything
// (server/auth.ts).

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-profile-check-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { buildApi } = await import("../api");
const { API_PROTOCOL_HEADER, API_PROTOCOL_VERSION } = await import("../../src/lib/protocol");

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

// Routes about no one profile. A new route belongs here only when it reads
// or writes no profile's data.
const NO_PROFILE = new Set([
  "GET /api/config",
  "GET /api/https",
  "POST /api/https/acknowledge-certificate",
  "GET /api/https/caddy-root-certificate",
  "GET /api/release-check",
  "PUT /api/release-check",
  "POST /api/release-check/now",
  "GET /api/image-proxy",
  "GET /api/profiles",
  "POST /api/profiles",
  "PATCH /api/profiles/:id",
  "DELETE /api/profiles/:id",
  "GET /api/profiles/:id/household-sources",
  "PUT /api/profiles/:id/household-sources",
  "GET /api/profiles/:id/devices",
  "PUT /api/profiles/:id/owner",
  "PUT /api/share/private-profiles/:id",
  "DELETE /api/share/private-profiles/:id",
  "POST /api/search",
  "GET /api/search/:mediaType/:tmdbId",
  "GET /api/tmdb/search",
  "GET /api/tmdb/client-key",
  "GET /api/tmdb/show/:id/season/:season",
]);
// Leaves out the asking profile when there is one.
const OPTIONAL_PROFILE = new Set(["GET /api/share/recipients"]);
// Adds the profile it names, so that profile is not on the server yet.
const ADDS_PROFILE = "POST /api/sync/profiles";

type Layer = {
  route?: { path: string; methods: Record<string, boolean> };
  handle: { stack?: Layer[] };
};

function apiRoutes(): string[] {
  const api = buildApi() as unknown as { stack: Layer[] };
  return api.stack.flatMap((layer) =>
    (layer.handle.stack ?? []).flatMap((inner) =>
      inner.route
        ? Object.keys(inner.route.methods).map(
            (method) => `${method.toUpperCase()} ${inner.route!.path}`,
          )
        : [],
    ),
  );
}

async function withApi(run: (baseUrl: string) => Promise<void>) {
  const app = express();
  app.use(buildApi());
  const server = await new Promise<import("node:http").Server>((resolve) => {
    const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
  });
  try {
    const { port } = server.address() as import("node:net").AddressInfo;
    await run(`http://127.0.0.1:${port}`);
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
}

function send(baseUrl: string, route: string, profileId?: string) {
  const [method, routePath] = route.split(" ");
  const headers: Record<string, string> = {
    "content-type": "application/json",
    [API_PROTOCOL_HEADER]: String(API_PROTOCOL_VERSION),
  };
  if (profileId) headers["x-profile-id"] = profileId;
  return fetch(`${baseUrl}${routePath.replace(/:\w+/g, "x")}`, {
    method,
    headers,
    body: method === "GET" ? undefined : "{}",
  });
}

/** Every table's row count, to show a refused request changed nothing. */
function rowCounts() {
  const tables = db
    .prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
    .all() as Array<{ name: string }>;
  return Object.fromEntries(
    tables.map(({ name }) => [
      name,
      (db.prepare(`SELECT COUNT(*) AS n FROM "${name}"`).get() as { n: number }).n,
    ]),
  );
}

test("the lists of routes for no one profile name routes that exist", () => {
  const routes = new Set(apiRoutes());
  assert.ok(routes.size > 50, "the API's routes were found");
  for (const route of [...NO_PROFILE, ...OPTIONAL_PROFILE, ADDS_PROFILE]) {
    assert.ok(routes.has(route), route);
  }
});

test("a profile route refuses a request that names no profile, or one the server doesn't have", async () => {
  // Some rows, so a write the check missed would show in the counts.
  db.prepare("INSERT INTO profiles (id, name) VALUES ('pat', 'Pat')").run();
  db.prepare("INSERT INTO shows (id, profileId, title) VALUES ('s1', 'pat', 'Dark')").run();
  db.prepare("INSERT INTO private_profiles (id, name) VALUES ('device-only', 'Robin')").run();
  const checked = apiRoutes().filter(
    (route) => !NO_PROFILE.has(route) && !OPTIONAL_PROFILE.has(route),
  );
  let before: Record<string, number> = {};
  await withApi(async (baseUrl) => {
    // The server records its instance id on its first answer.
    await send(baseUrl, "GET /api/config");
    before = rowCounts();
    for (const route of checked) {
      assert.equal((await send(baseUrl, route)).status, 400, `${route} with no profile`);
      if (route === ADDS_PROFILE) continue;
      const unknown = await send(baseUrl, route, "gone");
      assert.equal(unknown.status, 404, `${route} for a profile the server doesn't have`);
      assert.deepEqual(
        { ...(await unknown.json()), error: undefined },
        { error: undefined, profileNotFound: true, takenLocal: false, takenLocalBy: null },
        route,
      );
    }
    // A private profile is registered by identity only, so it has no
    // household data to reach.
    const privateShows = await send(baseUrl, "GET /api/shows", "device-only");
    assert.equal(privateShows.status, 404);
    assert.equal((await privateShows.json()).takenLocal, true);
  });
  assert.deepEqual(rowCounts(), before);
});

test("the recipient list leaves out the asking profile, and refuses one the server doesn't have", async () => {
  db.exec("DELETE FROM profiles; DELETE FROM private_profiles;");
  db.prepare("INSERT INTO profiles (id, name) VALUES ('pat', 'Pat'), ('lee', 'Lee')").run();
  db.prepare("INSERT INTO private_profiles (id, name) VALUES ('device-only', 'Robin')").run();
  await withApi(async (baseUrl) => {
    const ids = async (profileId?: string) =>
      (
        (await (await send(baseUrl, "GET /api/share/recipients", profileId)).json()) as Array<{
          id: string;
        }>
      )
        .map((row) => row.id)
        .sort();
    assert.deepEqual(await ids(), ["device-only", "lee", "pat"]);
    assert.deepEqual(await ids("pat"), ["device-only", "lee"]);
    assert.deepEqual(await ids("device-only"), ["lee", "pat"]);
    assert.equal((await send(baseUrl, "GET /api/share/recipients", "gone")).status, 404);
  });
});
