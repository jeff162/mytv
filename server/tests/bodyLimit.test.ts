import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-body-limit-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { buildApi } = await import("../api");

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

// Sent without the protocol header, so a body the parser accepts is refused
// by the protocol check (409) and changes nothing; a body it refuses is 413.
async function statusFor(baseUrl: string, method: string, route: string, bytes: number) {
  const response = await fetch(`${baseUrl}${route}`, {
    method,
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ padding: "x".repeat(bytes) }),
  });
  await response.arrayBuffer();
  return response.status;
}

test("only backup import and bulk sync take bodies over 1 MB", async () => {
  const app = express();
  app.use(buildApi());
  const server = await new Promise<import("node:http").Server>((resolve) => {
    const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
  });
  try {
    const { port } = server.address() as import("node:net").AddressInfo;
    const baseUrl = `http://127.0.0.1:${port}`;
    const twoMegabytes = 2 * 1024 * 1024;
    for (const route of [
      "/api/import",
      "/api/sync/push",
      "/api/sync/profiles",
      "/api/sync/titles",
    ]) {
      assert.equal(await statusFor(baseUrl, "POST", route, twoMegabytes), 409, route);
    }
    for (const [method, route] of [
      ["POST", "/api/shows"],
      ["POST", "/api/profiles"],
      ["POST", "/api/share/import"],
      ["PATCH", "/api/shows/some-id"],
    ]) {
      assert.equal(await statusFor(baseUrl, method, route, twoMegabytes), 413, route);
    }
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
});
