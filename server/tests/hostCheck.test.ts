import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import http from "node:http";
import type { AddressInfo } from "node:net";
import os from "node:os";
import path from "node:path";
import test from "node:test";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-host-check-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { buildApi } = await import("../api");
const { allowedHostNames, hostNameOf, refuseOtherHost } = await import("../hostCheck");
const { API_PROTOCOL_HEADER, API_PROTOCOL_VERSION } = await import("../../src/lib/protocol");

// The export the requests ask for is a profile's.
db.prepare("INSERT INTO profiles (id, name) VALUES ('pat', 'Pat')").run();

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

// The main port's order: the host check, the API, then the web app's page.
async function withServer(allowed: Set<string>, run: (port: number) => Promise<void>) {
  const app = express();
  app.use(refuseOtherHost(allowed));
  app.use(buildApi());
  app.get("/{*path}", (_req, res) => res.send("<!doctype html><title>MyTV</title>"));
  const server = await new Promise<http.Server>((resolve) => {
    const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
  });
  try {
    await run((server.address() as AddressInfo).port);
  } finally {
    await new Promise<void>((resolve, reject) =>
      server.close((error) => (error ? reject(error) : resolve())),
    );
  }
}

// `fetch` sets Host from the URL, so the request goes through `http` to name another.
function get(port: number, route: string, host: string) {
  return new Promise<{ status: number | undefined; body: string }>((resolve, reject) => {
    const headers = {
      host,
      [API_PROTOCOL_HEADER]: String(API_PROTOCOL_VERSION),
      "x-profile-id": "pat",
    };
    http
      .get({ host: "127.0.0.1", port, path: route, headers }, (res) => {
        let body = "";
        res.setEncoding("utf8");
        res.on("data", (chunk) => (body += chunk));
        res.on("end", () => resolve({ status: res.statusCode, body }));
      })
      .on("error", reject);
  });
}

test("a request made to another name gets neither the API nor the web app", async () => {
  await withServer(new Set(["localhost", "mytv.local"]), async (port) => {
    for (const host of [
      `rebound.example:${port}`,
      "rebound.example",
      `mytv.local.example:${port}`,
    ]) {
      const backup = await get(port, "/api/export?type=full", host);
      assert.equal(backup.status, 403, host);
      assert.ok(!backup.body.includes("profiles"), host);
      assert.ok(JSON.parse(backup.body).error.includes("ALLOWED_HOSTS"), host);
      const page = await get(port, "/", host);
      assert.equal(page.status, 403, host);
      assert.ok(!page.body.includes("<title>"), host);
    }
  });
});

test("the server's own names and any IP address are answered", async () => {
  await withServer(new Set(["localhost", "mytv.local"]), async (port) => {
    for (const host of [
      `localhost:${port}`,
      `MyTV.local:${port}`,
      "mytv.local.",
      `127.0.0.1:${port}`,
      "192.168.1.50",
      `[::1]:${port}`,
    ]) {
      assert.equal((await get(port, "/api/export?type=full", host)).status, 200, host);
      assert.equal((await get(port, "/", host)).status, 200, host);
    }
  });
});

test("the names are localhost, the mDNS and HTTPS names, the machine's own and ALLOWED_HOSTS", () => {
  const names = allowedHostNames({
    MDNS_NAME: "den",
    HTTPS_NAME: "tv.home.arpa",
    ALLOWED_HOSTS: "Den.Example.ts.net, tv.lan",
  });
  // den.home.arpa although HTTPS_NAME names another: .home.arpa is answered as .local is.
  for (const name of [
    "localhost",
    "den.local",
    "den.home.arpa",
    "tv.home.arpa",
    "den.example.ts.net",
    "tv.lan",
  ]) {
    assert.ok(names.has(name), name);
  }
  const machine = os.hostname().toLowerCase();
  for (const name of [machine, `${machine}.local`, `${machine}.home.arpa`]) {
    assert.ok(names.has(name), name);
  }
  assert.ok(allowedHostNames({}).has("mytv.home.arpa"));
});

test("a malformed ALLOWED_HOSTS stops the start, a malformed HTTPS_NAME only drops that name", () => {
  assert.throws(() => allowedHostNames({ ALLOWED_HOSTS: "https://tv.lan" }), /ALLOWED_HOSTS/);
  const names = allowedHostNames({ HTTPS_NAME: "https://tv.lan" });
  assert.ok(names.has("mytv.local"));
  assert.ok(!names.has("https://tv.lan"));
});

test("the name in a Host header leaves out the port, brackets, case and a final dot", () => {
  assert.equal(hostNameOf("MyTV.Local:3000"), "mytv.local");
  assert.equal(hostNameOf("mytv.local."), "mytv.local");
  assert.equal(hostNameOf("[::1]:3000"), "::1");
  assert.equal(hostNameOf("[fe80::1]"), "fe80::1");
  assert.equal(hostNameOf("192.168.1.50:3000"), "192.168.1.50");
});
