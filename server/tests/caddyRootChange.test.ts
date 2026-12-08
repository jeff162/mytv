import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import test from "node:test";

// A database in its own folder, with a bundled Caddy whose admin socket (in the folder's `caddy`)
// is answered by the fake below.
const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-caddy-root-"));
process.env.DB_NAME = path.join(tempDir, "test.db");
process.env.MYTV_CADDY = path.join(tempDir, "caddy-executable");
delete process.env.RUN_BUNDLED_CADDY;
fs.writeFileSync(process.env.MYTV_CADDY, "");
fs.mkdirSync(path.join(tempDir, "caddy"));

const { db } = await import("../db");
const { rememberedCaddyRoot } = await import("../caddyRootChange");
const httpsRoutes = (await import("../routes/https")).default;

// Two self-signed roots made with openssl, as two Caddy authorities would be.
const ROOT_A = `-----BEGIN CERTIFICATE-----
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
const ROOT_A_SHA256 =
  "9C:04:6C:1D:F0:0B:52:74:51:63:51:B6:67:75:28:02:31:06:D5:3F:2D:89:26:6A:01:75:B3:CE:6B:0B:88:60";
const ROOT_B = `-----BEGIN CERTIFICATE-----
MIIBvDCCAWGgAwIBAgIUdfcqboyAhKxopIt1pjlwW0WNoT0wCgYIKoZIzj0EAwIw
KjEoMCYGA1UEAwwfVGVzdCBMb2NhbCBBdXRob3JpdHkgLSBFQ0MgUm9vdDAgFw0y
NjEyMDgwMzU5MzFaGA8yMTI2MTExNDAzNTkzMVowKjEoMCYGA1UEAwwfVGVzdCBM
b2NhbCBBdXRob3JpdHkgLSBFQ0MgUm9vdDBZMBMGByqGSM49AgEGCCqGSM49AwEH
A0IABHH3mVDSmMELxqKM5G4nAOhP6EXR3h0ttosznl5IlGvkegRNJiUkEr77q+K4
EHtsn6JemtWhuGdFdn/H+4OCeJ6jYzBhMB0GA1UdDgQWBBQ6NHET6PEpbspqz5GP
C0kgnNFAcDAfBgNVHSMEGDAWgBQ6NHET6PEpbspqz5GPC0kgnNFAcDAPBgNVHRMB
Af8EBTADAQH/MA4GA1UdDwEB/wQEAwIBBjAKBggqhkjOPQQDAgNJADBGAiEA7Knz
5mHeUNh8YB8qvaegzjLE1SPDyReY3wH1g7pE2ooCIQCOK+uN/17jIjznVZp8s2kr
5irkZibz3OhU7AldRw7CPw==
-----END CERTIFICATE-----
`;
const ROOT_B_SHA256 =
  "2E:4D:56:AA:CF:38:C1:1B:95:62:E5:DC:57:FB:E3:93:B3:6D:66:49:87:D1:7B:C6:7C:52:40:E2:EF:E6:43:18";

// The root Caddy's admin interface gives, or null for an authority not made yet.
let caddyRoot: string | null = null;
const caddy = http.createServer((req, res) => {
  if (req.url === "/pki/ca/local" && caddyRoot) {
    res.writeHead(200, { "content-type": "application/json" });
    res.end(JSON.stringify({ root_certificate: caddyRoot }));
  } else {
    res.writeHead(404).end();
  }
});
await new Promise<void>((resolve) =>
  caddy.listen(path.join(tempDir, "caddy", "admin.sock"), resolve),
);

const app = express();
app.use(express.json());
app.use(httpsRoutes);
const server = await new Promise<http.Server>((resolve) => {
  const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
});
const baseUrl = `http://127.0.0.1:${(server.address() as import("node:net").AddressInfo).port}`;

test.after(async () => {
  await new Promise((resolve) => server.close(resolve));
  await new Promise((resolve) => caddy.close(resolve));
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  caddyRoot = null;
  db.exec("UPDATE instance SET caddyRootSha256 = NULL");
});

type HttpsAnswer = { certificate: { sha256: string; changed: boolean } | null };

async function https(): Promise<HttpsAnswer> {
  return (await (await fetch(`${baseUrl}/api/https`)).json()) as HttpsAnswer;
}

function acknowledge(sha256: string) {
  return fetch(`${baseUrl}/api/https/acknowledge-certificate`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ sha256 }),
  });
}

test("the first root seen is the one devices were given, with no change to report", async () => {
  caddyRoot = ROOT_A;
  const { certificate } = await https();
  assert.equal(certificate?.sha256, ROOT_A_SHA256);
  assert.equal(certificate?.changed, false);
  assert.equal(rememberedCaddyRoot(), ROOT_A_SHA256);
});

test("with no authority yet nothing is remembered, so the first one made is not a change", async () => {
  assert.equal((await https()).certificate, null);
  assert.equal(rememberedCaddyRoot(), null);
  caddyRoot = ROOT_B;
  assert.equal((await https()).certificate?.changed, false);
});

test("a new root is a change on every read until it is acknowledged", async () => {
  caddyRoot = ROOT_A;
  await https();
  caddyRoot = ROOT_B;
  assert.equal((await https()).certificate?.changed, true);
  assert.equal((await https()).certificate?.changed, true);
  // Still handed to devices, which need it.
  const download = await fetch(`${baseUrl}/api/https/caddy-root-certificate`);
  assert.equal(download.status, 200);
  assert.equal(await download.text(), ROOT_B);

  const response = await acknowledge(ROOT_B_SHA256);
  assert.equal(response.status, 200);
  assert.equal(((await response.json()) as HttpsAnswer).certificate?.changed, false);
  assert.equal((await https()).certificate?.changed, false);
  assert.equal(rememberedCaddyRoot(), ROOT_B_SHA256);
});

test("acknowledging a root Caddy no longer has is refused", async () => {
  caddyRoot = ROOT_A;
  await https();
  caddyRoot = ROOT_B;
  assert.equal((await https()).certificate?.changed, true);
  // The notice showed B, and Caddy's root changed again before the user answered.
  caddyRoot = ROOT_A;
  assert.equal((await acknowledge(ROOT_B_SHA256)).status, 409);
  assert.equal(rememberedCaddyRoot(), ROOT_A_SHA256);
});

test("acknowledging with no authority, or without a fingerprint, changes nothing", async () => {
  assert.equal((await acknowledge(ROOT_A_SHA256)).status, 404);
  caddyRoot = ROOT_A;
  const response = await fetch(`${baseUrl}/api/https/acknowledge-certificate`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: "{}",
  });
  assert.equal(response.status, 400);
  assert.equal(rememberedCaddyRoot(), null);
});
