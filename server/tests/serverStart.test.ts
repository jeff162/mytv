import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import fs from "node:fs";
import net from "node:net";
import os from "node:os";
import path from "node:path";
import test from "node:test";

import { claimInstance, databaseClaim } from "../../shared/instanceLock";

const repoRoot = path.resolve(import.meta.dirname, "../..");

// Starts server.ts in [dir], as a package would, on [port], and waits for it to exit. Not with
// spawnSync: a lock this process holds has to answer the new server's knock meanwhile.
function startServer(
  dir: string,
  port: number,
): Promise<{ status: number | null; stdout: string; stderr: string }> {
  fs.mkdirSync(path.join(dir, "dist"), { recursive: true });
  fs.writeFileSync(path.join(dir, "dist", "index.html"), "<!doctype html>");
  const child = spawn(
    process.execPath,
    ["--import", import.meta.resolve("tsx"), path.join(repoRoot, "server.ts")],
    {
      cwd: dir,
      env: {
        ...process.env,
        NODE_ENV: "production",
        APP_ROOT_PATH: dir,
        DB_NAME: path.join(dir, "mytv.db"),
        CACHE_DIR: path.join(dir, "cache"),
        PORT: String(port),
        MDNS_NAME: `mytv-start-test-${port}`,
        // A Caddy that does not exist: trying to start it would say so in the log.
        MYTV_CADDY: path.join(dir, "no-caddy"),
        MYTV_FLUTTER_WEB_DIR: path.join(dir, "no-flutter-web"),
      },
      timeout: 60_000,
    },
  );
  let stdout = "";
  let stderr = "";
  child.stdout.on("data", (chunk) => (stdout += chunk));
  child.stderr.on("data", (chunk) => (stderr += chunk));
  return new Promise((resolve) =>
    child.on("close", (status) => resolve({ status, stdout, stderr })),
  );
}

async function freePort(): Promise<number> {
  const probe = net.createServer();
  await new Promise<void>((resolve) => probe.listen(0, "127.0.0.1", resolve));
  const { port } = probe.address() as net.AddressInfo;
  await new Promise((resolve) => probe.close(resolve));
  return port;
}

// A second start, by a mistyped option say, once overwrote the running server's pidfile, and
// would have stopped its Caddy, which shares the data folder. The lock on the database keeps it
// from touching anything: not even opening the database.
test("a server whose database another MyTV holds touches nothing and says so", async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-start-"));
  const running = await claimInstance([databaseClaim(path.join(dir, "mytv.db"))]);
  assert.ok(running.owned);
  try {
    fs.writeFileSync(path.join(dir, "mytv.pid"), "4242\n");

    const result = await startServer(dir, await freePort());

    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, /Another MyTV is already using the database/);
    assert.equal(fs.existsSync(path.join(dir, "mytv.db")), false);
    assert.equal(fs.readFileSync(path.join(dir, "mytv.pid"), "utf8"), "4242\n");
    assert.doesNotMatch(result.stdout, /discovery|Server running/);
  } finally {
    running.release();
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

// Express 5 calls app.listen's callback when the listen fails too: a port held by some other
// program must not get a pidfile written, an mDNS announcement or a Caddy started.
test("a server that cannot take its port starts nothing that depends on it", async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-start-"));
  const holder = net.createServer();
  await new Promise<void>((resolve) => holder.listen(0, "0.0.0.0", resolve));
  try {
    const { port } = holder.address() as net.AddressInfo;
    fs.writeFileSync(path.join(dir, "mytv.pid"), "4242\n");

    const result = await startServer(dir, port);

    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, /already in use by another program/);
    assert.doesNotMatch(result.stdout, /Server running|discovery/);
    assert.doesNotMatch(result.stderr + result.stdout, /MYTV_CADDY|Caddy/);
    assert.equal(fs.readFileSync(path.join(dir, "mytv.pid"), "utf8"), "4242\n");
  } finally {
    holder.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

// An option the server did not know used to be ignored, so a typo started a second server.
test("an unknown option or --help prints the usage and starts nothing", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-start-"));
  try {
    const run = (arg: string) =>
      spawnSync(
        process.execPath,
        ["--import", import.meta.resolve("tsx"), path.join(repoRoot, "server.ts"), arg],
        {
          cwd: dir,
          env: { ...process.env, DB_NAME: path.join(dir, "mytv.db") },
          encoding: "utf8",
          timeout: 60_000,
        },
      );

    const typo = run("--systemd");
    assert.equal(typo.status, 2);
    assert.match(typo.stderr, /Unknown option --systemd/);
    assert.match(typo.stderr, /--systemd-unit/);

    const help = run("--help");
    assert.equal(help.status, 0, help.stderr);
    assert.match(help.stdout, /--server/);
    assert.match(help.stdout, new RegExp(`Data folder: ${dir}`));

    assert.deepEqual(fs.readdirSync(dir), []);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
