import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

import { bundledCaddyEnvironment, stopLeftOverCaddy } from "../bundledCaddy";
import { buildBundledCaddyfile, buildCaddyfile, bundledAdmin, readHttpsSettings } from "../caddy";

const repoRoot = path.resolve(import.meta.dirname, "../..");
const storageDir = path.join(os.tmpdir(), "My Data", "caddy");

// The admin address is what tells this installation's Caddy from any other,
// and a path too long for a socket would fail in Caddy with nothing to say why.
test("the bundled Caddy's admin socket is in its data folder, and a path too long for a socket is refused", () => {
  const socket = path.join(storageDir, "admin.sock");
  assert.deepEqual(bundledAdmin(storageDir, "linux")?.address, { socketPath: socket });
  assert.equal(bundledAdmin(storageDir, "darwin")?.listen, `unix/${socket}|0600`);
  assert.throws(() => bundledAdmin(path.join("/", "x".repeat(100)), "linux"), /DB_NAME/);
});

// Node cannot reach Caddy's socket on Windows, and a port would be open to
// every program and account on the machine, so there it has none.
test("on Windows the bundled Caddy has no admin interface", () => {
  const windowsDir = "C:\\Users\\Pat\\AppData\\Roaming\\MyTV\\caddy";
  assert.equal(bundledAdmin(windowsDir, "win32"), null);
  const caddyfile = buildBundledCaddyfile(readHttpsSettings({}), windowsDir, "win32");
  assert.ok(caddyfile.includes("\tadmin off\n"), caddyfile);
});

test("the bundled config serves the same sites as the printed one, after its own global options", () => {
  const settings = readHttpsSettings({ MDNS_NAME: "mytv", HTTPS_PORT: "4001" });
  const sitesOf = (caddyfile: string) =>
    caddyfile
      .replace(/^#.*\n/gm, "")
      .replace(/^\{\n[\s\S]*?\n\}\n/, "")
      .trim();
  const bundled = buildBundledCaddyfile(settings, storageDir, "linux");
  assert.equal(sitesOf(bundled), sitesOf(buildCaddyfile(settings)));
  assert.ok(bundled.includes(`\tstorage file_system \`${storageDir}\`\n`), bundled);
  assert.ok(
    bundled.includes(`\tadmin \`${bundledAdmin(storageDir, "linux")?.listen}\`\n`),
    bundled,
  );
  assert.match(bundled, /^\tskip_install_trust$/m);
  assert.match(bundled, /^\tauto_https disable_redirects$/m);
  assert.throws(() => buildBundledCaddyfile(settings, "/data/odd`name"), /backquote/);
});

// Caddy itself is the judge of its config, when `npm run fetch:caddy` has fetched it.
const caddy = path.join(
  repoRoot,
  "build",
  "caddy",
  `${process.platform}-${process.arch}`,
  process.platform === "win32" ? "caddy.exe" : "caddy",
);
test(
  "Caddy accepts the bundled config: its own admin interface, data in the data folder, root not trusted",
  { skip: !fs.existsSync(caddy) && "no Caddy fetched (npm run fetch:caddy)" },
  () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-caddy-"));
    try {
      const file = path.join(dir, "Caddyfile");
      fs.writeFileSync(file, buildBundledCaddyfile(readHttpsSettings({}), storageDir));
      const result = spawnSync(caddy, ["adapt", "--config", file, "--adapter", "caddyfile"], {
        encoding: "utf8",
      });
      assert.equal(result.status, 0, result.stderr);
      const config = JSON.parse(result.stdout);
      assert.equal(config.admin.listen, bundledAdmin(storageDir)?.listen);
      assert.equal(config.storage.root, storageDir);
      assert.equal(config.apps.pki.certificate_authorities.local.install_trust, false);
      // Not formatted the way Caddy writes it would be a warning on every start.
      assert.doesNotMatch(result.stderr, /not formatted/);
    } finally {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  },
);

// The server's account may have a home folder it cannot write (the .deb's sandbox hides /home), so
// everything Caddy keeps goes in its storage folder in the data folder.
test(
  "the bundled Caddy keeps its own data and config in its storage folder, not the home folder",
  { skip: !fs.existsSync(caddy) && "no Caddy fetched (npm run fetch:caddy)" },
  () => {
    const result = spawnSync(caddy, ["environ"], {
      encoding: "utf8",
      env: { ...bundledCaddyEnvironment(storageDir), HOME: "/nonexistent" },
    });
    assert.equal(result.status, 0, result.stderr);
    const environ = new Map(
      result.stdout.split("\n").map((line) => line.split("=", 2) as [string, string]),
    );
    assert.equal(environ.get("caddy.AppDataDir"), storageDir);
    assert.equal(environ.get("caddy.AppConfigDir"), storageDir);
  },
);

// On Windows a Caddy left running by a killed server is found by the process id kept in its data
// folder, and only ended when that process runs this installation's Caddy, since the id may have
// been given to another program since. Tried here with a stand-in process, on Linux, where the
// running executable can be read the same way.
test(
  "a Caddy left running is ended by its kept process id, and another program with that id is not",
  { skip: process.platform !== "linux" && "reads /proc" },
  async () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-pid-"));
    const pidFile = path.join(dir, "caddy.pid");
    const standIn = spawn(process.execPath, ["-e", "setInterval(() => {}, 1000)"]);
    const exited = new Promise((resolve) => standIn.once("exit", resolve));
    try {
      fs.writeFileSync(pidFile, String(standIn.pid));
      assert.equal(await stopLeftOverCaddy(pidFile, "/usr/bin/false"), true);
      assert.equal(standIn.exitCode, null, "another program's process was ended");
      assert.equal(await stopLeftOverCaddy(pidFile, process.execPath), true);
      await exited;
      // Nothing kept, or a process that is gone, starts Caddy as usual.
      assert.equal(await stopLeftOverCaddy(pidFile, process.execPath), true);
      assert.equal(await stopLeftOverCaddy(path.join(dir, "none.pid"), process.execPath), true);
    } finally {
      standIn.kill();
      fs.rmSync(dir, { recursive: true, force: true });
    }
  },
);
