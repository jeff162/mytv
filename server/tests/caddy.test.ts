import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import test from "node:test";

import { buildCaddyfile, readHttpsSettings } from "../caddy";

const repoRoot = path.resolve(import.meta.dirname, "../..");
const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-caddyfile-"));

test.after(() => {
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test("with HTTPS_PORT set, the Caddyfile gives each app an HTTPS site on both names, forwarding to its port", () => {
  const caddyfile = buildCaddyfile(
    readHttpsSettings({
      MDNS_NAME: "mytv",
      HTTPS_NAME: "mytv-pi.home.arpa",
      HTTPS_PORT: "4001",
      FLUTTER_WEB_HTTPS_PORT: "4002",
      PORT: "4000",
      FLUTTER_WEB_PORT: "4003",
    }),
  );
  const sites = caddyfile.replace(/^#.*\n/gm, "").trim();
  assert.equal(
    sites,
    [
      "mytv.local:4002, mytv-pi.home.arpa:4002 {",
      "\ttls internal",
      "\treverse_proxy 127.0.0.1:4003",
      "}",
      "",
      "mytv.local:4001, mytv-pi.home.arpa:4001 {",
      "\ttls internal",
      "\treverse_proxy 127.0.0.1:4000",
      "}",
    ].join("\n"),
  );
});

test("without settings, only the Flutter build has an HTTPS site", () => {
  const caddyfile = buildCaddyfile(readHttpsSettings({ MDNS_NAME: "mytv" }));
  const sites = caddyfile.replace(/^#.*\n/gm, "").trim();
  assert.equal(
    sites,
    [
      "mytv.local:3001, mytv.home.arpa:3001 {",
      "\ttls internal",
      "\treverse_proxy 127.0.0.1:3003",
      "}",
    ].join("\n"),
  );
});

test("without settings, the household port layout on the .local and .home.arpa forms of the mDNS name", () => {
  assert.deepEqual(readHttpsSettings({ MDNS_NAME: "mytv-dev" }), {
    names: ["mytv-dev.local", "mytv-dev.home.arpa"],
    httpsPort: null,
    flutterWebHttpsPort: 3001,
    port: 3000,
    flutterWebPort: 3003,
  });
  assert.deepEqual(readHttpsSettings({}).names, ["mytv.local", "mytv.home.arpa"]);
  assert.deepEqual(readHttpsSettings({ HTTPS_NAME: "mytv.local" }).names, ["mytv.local"]);
});

test("a malformed name or port is refused, naming the setting", () => {
  for (const [env, setting] of [
    [{ HTTPS_NAME: "https://mytv.home.arpa" }, "HTTPS_NAME"],
    [{ HTTPS_NAME: "mytv.home.arpa:3001" }, "HTTPS_NAME"],
    [{ MDNS_NAME: "my tv" }, "MDNS_NAME"],
    [{ HTTPS_PORT: "30o1" }, "HTTPS_PORT"],
    [{ FLUTTER_WEB_HTTPS_PORT: "70000" }, "FLUTTER_WEB_HTTPS_PORT"],
    [{ PORT: "0" }, "PORT"],
  ] as const) {
    assert.throws(() => readHttpsSettings(env), new RegExp(`^Error: ${setting} `), setting);
  }
});

// The guard for server/commandLine.ts being imported first: printing the
// file from a folder with no database must not create one there.
test("--caddyfile prints the file from .env without starting a server or opening the database", () => {
  fs.writeFileSync(path.join(tempDir, ".env"), "HTTPS_NAME=mytv-pi.home.arpa\n");
  const env = { ...process.env };
  for (const key of [
    "HTTPS_NAME",
    "MDNS_NAME",
    "HTTPS_PORT",
    "FLUTTER_WEB_HTTPS_PORT",
    "PORT",
    "DB_NAME",
  ]) {
    delete env[key];
  }
  const out = execFileSync(
    process.execPath,
    ["--import", import.meta.resolve("tsx"), path.join(repoRoot, "server.ts"), "--caddyfile"],
    { cwd: tempDir, env, encoding: "utf8", timeout: 60_000 },
  );
  assert.match(out, /^mytv\.local:3001, mytv-pi\.home\.arpa:3001 \{$/m);
  assert.deepEqual(fs.readdirSync(tempDir), [".env"]);
});

test("--caddyfile with a malformed setting exits with an error and prints no file", () => {
  fs.writeFileSync(path.join(tempDir, ".env"), "HTTPS_NAME=https://mytv.home.arpa\n");
  const env = { ...process.env };
  delete env.HTTPS_NAME;
  const result = spawnSync(
    process.execPath,
    ["--import", import.meta.resolve("tsx"), path.join(repoRoot, "server.ts"), "--caddyfile"],
    { cwd: tempDir, env, encoding: "utf8", timeout: 60_000 },
  );
  assert.equal(result.status, 1);
  assert.equal(result.stdout, "");
  assert.match(result.stderr, /HTTPS_NAME/);
});

// The guard for server/loadEnv.ts being imported first: server/db.ts reads
// DB_NAME as it loads, so `.env` must be loaded before then.
// AUTHORIZATION_REQUIRED makes the server refuse to start once its modules
// have loaded, before it listens or announces itself on the network.
// Its own port and mDNS name, so a MyTV already running on this machine does not stop it at the
// instance lock before it gets that far.
test("the server reads .env before its modules load, so DB_NAME there picks the database", async () => {
  const probe = net.createServer();
  await new Promise<void>((resolve) => probe.listen(0, "127.0.0.1", resolve));
  const { port } = probe.address() as net.AddressInfo;
  await new Promise((resolve) => probe.close(resolve));
  const dir = fs.mkdtempSync(path.join(tempDir, "env-"));
  fs.writeFileSync(
    path.join(dir, ".env"),
    `DB_NAME=from-env.db\nCACHE_DIR=${path.join(dir, "cache")}\n`,
  );
  const env: NodeJS.ProcessEnv = {
    ...process.env,
    AUTHORIZATION_REQUIRED: "true",
    PORT: String(port),
    MDNS_NAME: `mytv-env-test-${port}`,
  };
  delete env.DB_NAME;
  delete env.CACHE_DIR;
  const result = spawnSync(
    process.execPath,
    ["--import", import.meta.resolve("tsx"), path.join(repoRoot, "server.ts")],
    { cwd: dir, env, encoding: "utf8", timeout: 60_000 },
  );
  assert.match(result.stderr, /AUTHORIZATION_REQUIRED/);
  const files = fs.readdirSync(dir);
  assert.ok(files.includes("from-env.db"), files.join(", "));
  assert.ok(!files.includes("mytv.db"), files.join(", "));
});
