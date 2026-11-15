import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-server-identity-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { getInstanceId, setInstanceId, refuseOtherServer, INSTANCE_ID_HEADER } =
  await import("../instance");
const profilesRoutes = (await import("../routes/profiles")).default;

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec("DELETE FROM profiles;");
});

async function withApp(run: (baseUrl: string) => Promise<void>) {
  const app = express();
  app.use(express.json());
  app.use(refuseOtherServer);
  app.use(profilesRoutes);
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

function createProfile(baseUrl: string, headers: Record<string, string>) {
  return fetch(`${baseUrl}/api/profiles`, {
    method: "POST",
    headers: { "content-type": "application/json", ...headers },
    body: JSON.stringify({ name: "Jo" }),
  });
}

const profileCount = () =>
  (db.prepare("SELECT COUNT(*) AS count FROM profiles").get() as { count: number }).count;

test("a request for this server, or naming none, is served", async () => {
  await withApp(async (baseUrl) => {
    assert.equal((await createProfile(baseUrl, {})).status, 200);
    assert.equal(
      (await createProfile(baseUrl, { [INSTANCE_ID_HEADER]: getInstanceId() })).status,
      200,
    );
  });
  assert.equal(profileCount(), 2);
});

test("a request for the server this was before a Replace is refused before it runs", async () => {
  const before = getInstanceId();
  // A full Replace from another system's backup, while devices are connected.
  setInstanceId("restored-from-elsewhere");
  try {
    await withApp(async (baseUrl) => {
      const response = await createProfile(baseUrl, { [INSTANCE_ID_HEADER]: before });
      assert.equal(response.status, 409);
      assert.equal(response.headers.get(INSTANCE_ID_HEADER), "restored-from-elsewhere");
      const body = (await response.json()) as { serverChanged?: boolean };
      assert.equal(body.serverChanged, true);
    });
    assert.equal(profileCount(), 0);
  } finally {
    setInstanceId(before);
  }
});
