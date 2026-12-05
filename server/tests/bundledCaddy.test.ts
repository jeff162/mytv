import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

import { buildBundledCaddyfile, buildCaddyfile, bundledAdmin, readHttpsSettings } from "../caddy";

const repoRoot = path.resolve(import.meta.dirname, "../..");
const storageDir = path.join(os.tmpdir(), "My Data", "caddy");

// The admin address is what tells this installation's Caddy from any other,
// and a path too long for a socket would fail in Caddy with nothing to say why.
test("the bundled Caddy's admin socket is in its data folder, and a path too long for a socket is refused", () => {
  const socket = path.join(storageDir, "admin.sock");
  assert.deepEqual(bundledAdmin(storageDir, "linux").address, { socketPath: socket });
  assert.equal(bundledAdmin(storageDir, "darwin").listen, `unix/${socket}|0600`);
  assert.throws(() => bundledAdmin(path.join("/", "x".repeat(100)), "linux"), /DB_NAME/);
});

// Node cannot reach a Unix socket on Windows, so there each data folder gets
// its own loopback port, the same one every start and whatever its case.
test("on Windows the bundled Caddy's admin interface is a loopback port chosen from its data folder", () => {
  const admin = bundledAdmin("C:\\Users\\Pat\\AppData\\Roaming\\MyTV\\caddy", "win32");
  assert.match(admin.listen, /^127\.0\.0\.1:2\d{4}$/);
  assert.deepEqual(admin.address, { host: admin.listen });
  assert.equal(
    bundledAdmin("c:\\users\\pat\\appdata\\roaming\\mytv\\caddy", "win32").listen,
    admin.listen,
  );
  assert.notEqual(bundledAdmin("D:\\MyTV\\mytv-data\\caddy", "win32").listen, admin.listen);
});

test("the bundled config serves the same sites as the printed one, after its own global options", () => {
  const settings = readHttpsSettings({ MDNS_NAME: "mytv", HTTPS_PORT: "4001" });
  const sitesOf = (caddyfile: string) =>
    caddyfile
      .replace(/^#.*\n/gm, "")
      .replace(/^\{\n[\s\S]*?\n\}\n/, "")
      .trim();
  const bundled = buildBundledCaddyfile(settings, storageDir);
  assert.equal(sitesOf(bundled), sitesOf(buildCaddyfile(settings)));
  assert.ok(bundled.includes(`\tstorage file_system \`${storageDir}\`\n`), bundled);
  assert.ok(bundled.includes(`\tadmin \`${bundledAdmin(storageDir).listen}\`\n`), bundled);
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
      assert.equal(config.admin.listen, bundledAdmin(storageDir).listen);
      assert.equal(config.storage.root, storageDir);
      assert.equal(config.apps.pki.certificate_authorities.local.install_trust, false);
      // Not formatted the way Caddy writes it would be a warning on every start.
      assert.doesNotMatch(result.stderr, /not formatted/);
    } finally {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  },
);
