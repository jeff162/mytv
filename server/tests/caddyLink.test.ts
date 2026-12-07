import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import test from "node:test";

import { readHttpsSettings } from "../caddy";
import {
  flutterWebSite,
  nameForDevices,
  readRootCertificate,
  siteForwardingTo,
} from "../caddyLink";

const repoRoot = path.resolve(import.meta.dirname, "../..");
const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-caddylink-"));

test.after(() => {
  fs.rmSync(tempDir, { recursive: true, force: true });
});

// Made with openssl: a self-signed root, a certificate it issued for a site, and an intermediate
// it issued, which is a CA but not a root.
const ROOT = `-----BEGIN CERTIFICATE-----
MIIBvDCCAWGgAwIBAgIUNfPdvW7EV5Tyhb5ppbQ6CqK5PHYwCgYIKoZIzj0EAwIw
KjEoMCYGA1UEAwwfVGVzdCBMb2NhbCBBdXRob3JpdHkgLSBFQ0MgUm9vdDAgFw0y
NjEyMDYwMzI4MDFaGA8yMTI2MTExMjAzMjgwMVowKjEoMCYGA1UEAwwfVGVzdCBM
b2NhbCBBdXRob3JpdHkgLSBFQ0MgUm9vdDBZMBMGByqGSM49AgEGCCqGSM49AwEH
A0IABMwBx4ReeT8ZhHANOckMT3dLpo0R4KgLP+5FiP7WggCtwFW/qK7SRgl/lR3d
4kM6G7YdavMNWjYtGE/Vtj9kYFqjYzBhMB0GA1UdDgQWBBQ8OtoYcf+SwyFklU/g
MVudPmSzsDAfBgNVHSMEGDAWgBQ8OtoYcf+SwyFklU/gMVudPmSzsDAPBgNVHRMB
Af8EBTADAQH/MA4GA1UdDwEB/wQEAwIBBjAKBggqhkjOPQQDAgNJADBGAiEA3/Wi
nDr/Y7605mXGO/+IsGoBDahRa5rX0m8O8hjzKJQCIQDk0E1i4cCNBFGNg7wZsuoH
PDmeCjUEsdm5HjpW4JTd/g==
-----END CERTIFICATE-----
`;
const ROOT_SHA256 =
  "9C:04:6C:1D:F0:0B:52:74:51:63:51:B6:67:75:28:02:31:06:D5:3F:2D:89:26:6A:01:75:B3:CE:6B:0B:88:60";
const SITE = `-----BEGIN CERTIFICATE-----
MIIBsTCCAVigAwIBAgIUQYlXt/0HJJwPR2nVUkxXa8yVD4UwCgYIKoZIzj0EAwIw
KjEoMCYGA1UEAwwfVGVzdCBMb2NhbCBBdXRob3JpdHkgLSBFQ0MgUm9vdDAgFw0y
NjEyMDYwMzI4MDFaGA8yMTI2MTExMjAzMjgwMVowGTEXMBUGA1UEAwwObXl0di5o
b21lLmFycGEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQ9RicBTDRkDj4b7mFr
Egt/NvQqXlSVBUqtRi4DHIR2BZNktyWbTKcvmD5PyZSjjkWDG2NZqLE37JlXE5i7
pmpLo2swaTAMBgNVHRMBAf8EAjAAMBkGA1UdEQQSMBCCDm15dHYuaG9tZS5hcnBh
MB0GA1UdDgQWBBSXvpws9NaLZLzAv+Ldw6Tsj0BMGDAfBgNVHSMEGDAWgBQ8OtoY
cf+SwyFklU/gMVudPmSzsDAKBggqhkjOPQQDAgNHADBEAiASGQQfUfJuXOL+26vP
uUAno8zukmpB9yr1gKaoCN6OaQIgejwa3saecR235Vrnc1bsxkddqRoiBNTlEuk/
syBJBs8=
-----END CERTIFICATE-----
`;
const INTERMEDIATE = `-----BEGIN CERTIFICATE-----
MIIBnjCCAUOgAwIBAgIUQYlXt/0HJJwPR2nVUkxXa8yVD4YwCgYIKoZIzj0EAwIw
KjEoMCYGA1UEAwwfVGVzdCBMb2NhbCBBdXRob3JpdHkgLSBFQ0MgUm9vdDAgFw0y
NjEyMDYwMzI4MDFaGA8yMTI2MTExMjAzMjgwMVowHDEaMBgGA1UEAwwRVGVzdCBJ
bnRlcm1lZGlhdGUwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQTmMXbJARIJqeP
pknJZ4wOzMva45pbX2JIdnPkobt2bmF37s2eRL9tDGhBsTkGcS/xrWY7DjZQ+bEa
CKDLexUEo1MwUTAPBgNVHRMBAf8EBTADAQH/MB0GA1UdDgQWBBS1A7sU/+IGfTww
PdXOa9DsX7zbdDAfBgNVHSMEGDAWgBQ8OtoYcf+SwyFklU/gMVudPmSzsDAKBggq
hkjOPQQDAgNJADBGAiEAxqmgrp5kqG3Hq2gB8uG6XzT2tWw+Uh1M/4ignYBJD30C
IQDVKtUzr10QFGYRa7rpxATtrULSazy53r16R8ERpLHsOw==
-----END CERTIFICATE-----
`;

type Answers = Record<string, { status: number; body: string }>;

// A stand-in for Caddy's admin interface on a socket, answering each path from `answers`.
async function fakeAdmin(socketPath: string, answers: Answers): Promise<() => Promise<void>> {
  fs.mkdirSync(path.dirname(socketPath), { recursive: true });
  const server = http.createServer((req, res) => {
    const answer = answers[req.url ?? ""] ?? { status: 404, body: "{}" };
    res.writeHead(answer.status, { "Content-Type": "application/json" }).end(answer.body);
  });
  await new Promise<void>((resolve) => server.listen(socketPath, resolve));
  return () => new Promise((resolve) => server.close(() => resolve()));
}

function caAnswer(rootCertificate: string) {
  return {
    status: 200,
    body: JSON.stringify({ id: "local", root_certificate: rootCertificate }),
  };
}

// The site blocks of the bundled config, as Caddy's admin interface gives them.
function caddySite(listen: string, hosts: string[] | null, dial: string) {
  return {
    listen: [listen],
    routes: [
      {
        ...(hosts ? { match: [{ host: hosts }] } : {}),
        handle: [
          {
            handler: "subroute",
            routes: [{ handle: [{ handler: "reverse_proxy", upstreams: [{ dial }] }] }],
          },
        ],
        terminal: true,
      },
    ],
  };
}

test("only a self-signed CA certificate is passed on from the admin interface", async () => {
  const socketPath = path.join(tempDir, "certificate.sock");
  const answers: Answers = {};
  const close = await fakeAdmin(socketPath, answers);
  try {
    answers["/pki/ca/local"] = caAnswer(ROOT);
    const root = await readRootCertificate({ admin: { socketPath } });
    assert.equal(root?.sha256, ROOT_SHA256);
    assert.equal(root?.name, "Test Local Authority - ECC Root");
    assert.equal(root?.expires.toISOString().slice(0, 10), "2126-11-12");
    assert.equal(root?.pem, ROOT);

    for (const refused of [SITE, INTERMEDIATE, "not a certificate"]) {
      answers["/pki/ca/local"] = caAnswer(refused);
      assert.equal(await readRootCertificate({ admin: { socketPath } }), null);
    }
    answers["/pki/ca/local"] = {
      status: 404,
      body: '{"error":"no certificate authority configured with id: local"}',
    };
    assert.equal(await readRootCertificate({ admin: { socketPath } }), null);
  } finally {
    await close();
  }
  assert.equal(await readRootCertificate({ admin: { socketPath } }), null);
});

// The bundled Caddy on Windows has no admin interface, so its certificate is read from its data
// folder, where Caddy's file storage keeps it, and checked the same way.
test("without an admin interface the root certificate is read from Caddy's data folder", async () => {
  const storageDir = path.join(tempDir, "storage");
  const file = path.join(storageDir, "pki", "authorities", "local", "root.crt");
  assert.equal(await readRootCertificate({ storageDir }), null);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, ROOT);
  assert.equal((await readRootCertificate({ storageDir }))?.sha256, ROOT_SHA256);
  fs.writeFileSync(file, INTERMEDIATE);
  assert.equal(await readRootCertificate({ storageDir }), null);
});

test("without an admin interface the Flutter build's site is the one in the settings", async () => {
  const settings = readHttpsSettings({ MDNS_NAME: "tv", FLUTTER_WEB_HTTPS_PORT: "3001" });
  assert.deepEqual(await flutterWebSite({ storageDir: tempDir }, settings), {
    names: settings.names,
    port: 3001,
  });
});

test("the Flutter build's site is the HTTPS one forwarding to its port on this machine", () => {
  const bundled = {
    apps: {
      http: {
        servers: {
          srv0: caddySite(":4002", ["mytv.local", "mytv.home.arpa"], "127.0.0.1:4000"),
          srv1: caddySite(":4001", ["mytv.local", "mytv.home.arpa"], "127.0.0.1:4003"),
        },
      },
    },
  };
  assert.deepEqual(siteForwardingTo(bundled, 4003), {
    names: ["mytv.local", "mytv.home.arpa"],
    port: 4001,
  });

  // A household's own Caddyfile: a name with no port is served on 443.
  const own = {
    apps: {
      http: {
        servers: {
          srv0: {
            listen: [":443"],
            routes: [
              ...caddySite(":443", ["nas.home.arpa"], "192.168.1.60:3003").routes,
              ...caddySite(":443", ["tv.home.arpa"], "localhost:3003").routes,
            ],
          },
        },
      },
    },
  };
  assert.deepEqual(siteForwardingTo(own, 3003), { names: ["tv.home.arpa"], port: 443 });

  // `http://tv.local:3005`: Caddy skips automatic HTTPS for the name.
  const plain = {
    apps: {
      http: {
        servers: {
          srv0: {
            ...caddySite(":3005", ["tv.local"], "127.0.0.1:3003"),
            automatic_https: { skip: ["tv.local"] },
          },
        },
      },
    },
  };
  assert.equal(siteForwardingTo(plain, 3003), null);

  // `:3006 { tls internal ... }`: HTTPS for any name.
  const anyName = {
    apps: {
      http: {
        servers: {
          srv0: { ...caddySite(":3006", null, "[::1]:3003"), tls_connection_policies: [{}] },
        },
      },
    },
  };
  assert.deepEqual(siteForwardingTo(anyName, 3003), { names: [], port: 3006 });
  assert.equal(siteForwardingTo(null, 3003), null);
});

test("the site comes from .env when Caddy's admin interface does not answer, and from Caddy when it does", async () => {
  const settings = readHttpsSettings({ MDNS_NAME: "mytv", FLUTTER_WEB_HTTPS_PORT: "4001" });
  const socketPath = path.join(tempDir, "config.sock");
  assert.deepEqual(await flutterWebSite({ admin: { socketPath } }, settings), {
    names: ["mytv.local", "mytv.home.arpa"],
    port: 4001,
  });
  const answers: Answers = {
    "/config/": {
      status: 200,
      body: JSON.stringify({
        apps: {
          http: { servers: { srv0: caddySite(":443", ["tv.home.arpa"], "localhost:3003") } },
        },
      }),
    },
  };
  const close = await fakeAdmin(socketPath, answers);
  try {
    assert.deepEqual(await flutterWebSite({ admin: { socketPath } }, settings), {
      names: ["tv.home.arpa"],
      port: 443,
    });
    answers["/config/"].body = "null";
    assert.equal(await flutterWebSite({ admin: { socketPath } }, settings), null);
  } finally {
    await close();
  }
});

test("devices are given the DNS name when it resolves to this machine, and the .local name otherwise", async () => {
  const names = ["mytv.local", "mytv.home.arpa"];
  const own = new Set(["192.168.1.50", "100.64.0.5"]);
  const resolving = (map: Record<string, string[]>) => async (name: string) => map[name] ?? [];

  assert.equal(
    await nameForDevices(names, resolving({ "mytv.home.arpa": ["100.64.0.5"] }), own),
    "mytv.home.arpa",
  );
  // No record, a record for another machine, or the loopback entry Debian's /etc/hosts gives the
  // machine's own name.
  for (const found of [[], ["192.168.1.99"], ["127.0.1.1"]]) {
    assert.equal(
      await nameForDevices(names, resolving({ "mytv.home.arpa": found }), own),
      "mytv.local",
      found.join(),
    );
  }
  assert.equal(await nameForDevices(["tv.home.arpa"], resolving({}), own), "tv.home.arpa");
  assert.equal(await nameForDevices([], resolving({}), own), null);
});

// Run as the `mytv` command runs it, from the data folder, with the installation's Caddy
// configured: it must ask that Caddy, and not open the database.
test(
  "--certificate-fingerprint prints the bundled Caddy's root fingerprints without opening the database",
  { skip: process.platform === "win32" },
  async () => {
    const dataDir = fs.mkdtempSync(path.join(tempDir, "data-"));
    const close = await fakeAdmin(path.join(dataDir, "caddy", "admin.sock"), {
      "/pki/ca/local": caAnswer(ROOT),
    });
    try {
      const env: NodeJS.ProcessEnv = { ...process.env, MYTV_CADDY: process.execPath };
      delete env.DB_NAME;
      delete env.RUN_BUNDLED_CADDY;
      delete env.MYTV_ENV_FILE;
      const out = await new Promise<string>((resolve, reject) => {
        // Not execFileSync, which would keep the fake admin interface from answering.
        execFile(
          process.execPath,
          [
            "--import",
            import.meta.resolve("tsx"),
            path.join(repoRoot, "server.ts"),
            "--certificate-fingerprint",
          ],
          { cwd: dataDir, env, encoding: "utf8", timeout: 60_000 },
          (err, stdout) => (err ? reject(err) : resolve(stdout)),
        );
      });
      assert.match(out, new RegExp(`SHA-256: ${ROOT_SHA256}`));
      assert.match(out, /SHA-1: {3}[0-9A-F:]{59}/);
      assert.deepEqual(fs.readdirSync(dataDir), ["caddy"]);
    } finally {
      await close();
    }
  },
);
