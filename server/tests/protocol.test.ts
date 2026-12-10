import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-protocol-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { buildApi } = await import("../api");
const { INSTANCE_ID_HEADER } = await import("../instance");
const { API_PROTOCOL_HEADER, API_PROTOCOL_VERSION } = await import("../../src/lib/protocol");
const { SHARED_MESSAGES } = await import("../../src/lib/sharedMessages");

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

async function withApi(run: (baseUrl: string) => Promise<void>) {
  const app = express();
  app.use(buildApi());
  app.use((_req, res) => res.status(404).send("not found"));
  const server = await new Promise<import("node:http").Server>((resolve) => {
    const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
  });
  try {
    const { port } = server.address() as import("node:net").AddressInfo;
    await run(`http://127.0.0.1:${port}`);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
}

const withProtocol = (version: number | string) => ({ [API_PROTOCOL_HEADER]: String(version) });

test("a request naming this protocol is served", async () => {
  await withApi(async (baseUrl) => {
    const response = await fetch(`${baseUrl}/api/profiles`, {
      headers: withProtocol(API_PROTOCOL_VERSION),
    });
    assert.equal(response.status, 200);
  });
});

test("a request without the header, or naming an older protocol, is told to update the app", async () => {
  await withApi(async (baseUrl) => {
    for (const headers of [{}, withProtocol(API_PROTOCOL_VERSION - 1), withProtocol("one")]) {
      const response = await fetch(`${baseUrl}/api/profiles`, { headers });
      assert.equal(response.status, 409);
      assert.equal(response.headers.get(API_PROTOCOL_HEADER), String(API_PROTOCOL_VERSION));
      assert.deepEqual(await response.json(), {
        error: SHARED_MESSAGES.protocolClientOlder,
        protocolMismatch: true,
        update: "client",
        protocol: API_PROTOCOL_VERSION,
      });
    }
  });
});

test("a request naming a newer protocol is told to update the server, and changes nothing", async () => {
  await withApi(async (baseUrl) => {
    const response = await fetch(`${baseUrl}/api/profiles`, {
      method: "POST",
      headers: { "content-type": "application/json", ...withProtocol(API_PROTOCOL_VERSION + 1) },
      body: JSON.stringify({ name: "Jo" }),
    });
    assert.equal(response.status, 409);
    const body = await response.json();
    assert.equal(body.update, "server");
    assert.equal(body.error, SHARED_MESSAGES.protocolServerOlder);
    assert.equal(
      (db.prepare("SELECT COUNT(*) AS count FROM profiles").get() as { count: number }).count,
      0,
    );
  });
});

test("the protocol is checked before the server's identity", async () => {
  await withApi(async (baseUrl) => {
    const response = await fetch(`${baseUrl}/api/profiles`, {
      headers: { [INSTANCE_ID_HEADER]: "another-server", ...withProtocol(0) },
    });
    assert.equal(response.status, 409);
    assert.equal((await response.json()).protocolMismatch, true);
  });
});

test("config, posters, the certificate and pages outside the API need no header", async () => {
  await withApi(async (baseUrl) => {
    const config = await fetch(`${baseUrl}/api/config`);
    assert.equal(config.status, 200);
    assert.equal(config.headers.get(API_PROTOCOL_HEADER), String(API_PROTOCOL_VERSION));
    assert.equal((await config.json()).protocol, API_PROTOCOL_VERSION);
    for (const route of ["/api/image-proxy", "/api/https/caddy-root-certificate", "/index.html"]) {
      const response = await fetch(`${baseUrl}${route}`);
      assert.notEqual(response.status, 409, route);
    }
  });
});

// Express matches routes regardless of case unless told otherwise, while the
// checks before the routes compare the path as written, so a path in other
// capitals once skipped the protocol check and still reached its route.
test("a path in other capitals reaches no route", async () => {
  await withApi(async (baseUrl) => {
    const unversioned = await fetch(`${baseUrl}/API/export?type=full`);
    assert.equal(unversioned.status, 404);
    const versioned = await fetch(`${baseUrl}/Api/profiles`, {
      headers: withProtocol(API_PROTOCOL_VERSION),
    });
    assert.equal(versioned.status, 404);
  });
});

test("every router in the API matches paths case-sensitively", () => {
  type Layer = { handle: { stack?: Layer[]; caseSensitive?: boolean } };
  const api = buildApi() as unknown as { stack: Layer[]; caseSensitive?: boolean };
  const routers = api.stack.map((layer) => layer.handle).filter((handle) => handle.stack);
  assert.ok(routers.length > 10, "the API's routers were found");
  assert.equal(api.caseSensitive, true);
  for (const router of routers) assert.equal(router.caseSensitive, true);
});
