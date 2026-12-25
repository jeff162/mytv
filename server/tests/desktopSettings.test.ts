import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import dotenv from "dotenv";

import {
  DESKTOP_SETTINGS,
  applyEnvUpdates,
  saveEnvFile,
  testTmdbKey,
  validateSettings,
} from "../../electron/desktopSettings";

const handEdited = [
  "# My settings",
  "TMDB_API_KEY=oldkey",
  "# PROVIDE_TMDB_KEY_TO_CLIENTS=true",
  "MDNS_NAME=mytv-dev",
  "",
  "DB_NAME=custom.db",
  "",
].join("\n");

test("saving one setting leaves the rest of a hand-edited file as it was", () => {
  const out = applyEnvUpdates(handEdited, { TMDB_API_KEY: "newkey" });
  assert.equal(out, handEdited.replace("TMDB_API_KEY=oldkey", "TMDB_API_KEY=newkey"));
});

test("a setting with no line, or only a commented-out one, is added and the comment kept", () => {
  const out = applyEnvUpdates(handEdited, { PROVIDE_TMDB_KEY_TO_CLIENTS: "true" });
  assert.ok(out.includes("# PROVIDE_TMDB_KEY_TO_CLIENTS=true\n"));
  assert.equal(dotenv.parse(out).PROVIDE_TMDB_KEY_TO_CLIENTS, "true");
  assert.equal(dotenv.parse(out).DB_NAME, "custom.db");
});

test("the saved value is the one dotenv reads, even when the file assigned it twice", () => {
  const text = "PORT=3000\nexport PORT=3100\nPORT = 3200\n";
  const out = applyEnvUpdates(text, { PORT: "4000" });
  assert.equal(dotenv.parse(out).PORT, "4000");
  assert.equal(out.match(/PORT/g)?.length, 1);
});

test("server names with spaces, '#' and quotes read back exactly", () => {
  for (const name of ["Living Room", "Den's #1 Server", 'The "Den"', "  "]) {
    const out = applyEnvUpdates("", { MYTV_SERVER_NAME: name });
    assert.equal(dotenv.parse(out).MYTV_SERVER_NAME, name, out);
  }
});

test("a cleared setting is written empty, so another .env file cannot supply it", () => {
  const out = applyEnvUpdates(handEdited, { TMDB_API_KEY: "" });
  const loaded = dotenv.parse(out);
  assert.equal(loaded.TMDB_API_KEY, "");
  assert.ok(Object.hasOwn(loaded, "TMDB_API_KEY"));
});

test("Windows line endings are kept", () => {
  const out = applyEnvUpdates("A=1\r\nTMDB_API_KEY=x\r\n", { TMDB_API_KEY: "y", PORT: "3001" });
  assert.equal(out, "A=1\r\nTMDB_API_KEY=y\r\nPORT=3001\r\n");
});

test("a new file holds just the saved settings", () => {
  assert.equal(applyEnvUpdates("", { TMDB_API_KEY: "abc" }), "TMDB_API_KEY=abc\n");
});

function envFile(t: test.TestContext, text: string, mode: number): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-env-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const envPath = path.join(dir, ".env");
  fs.writeFileSync(envPath, text, { mode });
  return envPath;
}

test("a save that fails partway leaves the old file as it was", (t) => {
  const envPath = envFile(t, handEdited, 0o600);
  const write = fs.writeFileSync;
  t.mock.method(fs, "writeFileSync", (file: string, text: string, options: object) => {
    write(file, text.slice(0, 10), options);
    throw new Error("ENOSPC: no space left on device");
  });
  assert.throws(() => saveEnvFile(envPath, { TMDB_API_KEY: "newkey" }), /ENOSPC/);
  assert.equal(fs.readFileSync(envPath, "utf8"), handEdited);
  assert.deepEqual(fs.readdirSync(path.dirname(envPath)), [".env"]);
});

test(
  "a save keeps the file's permissions, whatever an earlier save left behind",
  { skip: process.platform === "win32" },
  (t) => {
    const envPath = envFile(t, handEdited, 0o600);
    fs.writeFileSync(`${envPath}.tmp`, "left behind", { mode: 0o644 });
    saveEnvFile(envPath, { TMDB_API_KEY: "newkey" });
    assert.equal(fs.statSync(envPath).mode & 0o777, 0o600);
    assert.equal(dotenv.parse(fs.readFileSync(envPath, "utf8")).TMDB_API_KEY, "newkey");
  },
);

test("validation refuses values the server would misread and accepts empty ones", () => {
  const errors = validateSettings({
    PORT: "70000",
    MDNS_NAME: "mytv.local",
    TMDB_WATCH_REGION: "USA",
    TMDB_API_KEY: "abc\ndef",
    DB_NAME: "other.db",
    PROVIDE_TMDB_KEY_TO_CLIENTS: "yes",
  });
  assert.deepEqual(Object.keys(errors).sort(), [
    "DB_NAME",
    "MDNS_NAME",
    "PORT",
    "PROVIDE_TMDB_KEY_TO_CLIENTS",
    "TMDB_API_KEY",
    "TMDB_WATCH_REGION",
  ]);
  assert.deepEqual(
    validateSettings({
      PORT: "",
      MDNS_NAME: "mytv-test",
      TMDB_WATCH_REGION: "gb",
      TMDB_API_KEY: "eyJhbGciOi.J9-x_y",
      PROVIDE_TMDB_KEY_TO_CLIENTS: "",
      // On unless set to false, so the panel saves it as false when turned off.
      RUN_BUNDLED_CADDY: "false",
      MYTV_SERVER_NAME: "Den",
    }),
    {},
  );
});

const answering = (status: number) => (async () => new Response("{}", { status })) as typeof fetch;

test("the key test tells a working key, a rejected one, the access token and no connection apart", async () => {
  assert.equal((await testTmdbKey("abc123", answering(200))).result, "ok");
  assert.equal((await testTmdbKey("abc123", answering(401))).result, "rejected");
  const token = await testTmdbKey("eyJhbGciOiJIUzI1NiJ9.x.y", answering(401));
  assert.equal(token.result, "rejected");
  assert.notEqual(token.message, (await testTmdbKey("abc123", answering(401))).message);
  assert.equal((await testTmdbKey("abc123", answering(503))).result, "unreachable");
  const offline = (async () => {
    throw new TypeError("fetch failed");
  }) as typeof fetch;
  assert.equal((await testTmdbKey("abc123", offline)).result, "unreachable");
  assert.equal((await testTmdbKey("", answering(200))).result, "rejected");
});

test("the key test sends the key the way the server does", async () => {
  let asked = "";
  const recording = (async (url: string | URL | Request) => {
    asked = String(url);
    return new Response("{}", { status: 200 });
  }) as typeof fetch;
  await testTmdbKey("a b&c", recording);
  assert.equal(new URL(asked).searchParams.get("api_key"), "a b&c");
});

test("only the TMDB key and what goes with it are on the TMDB tab", () => {
  assert.deepEqual(
    DESKTOP_SETTINGS.filter((s) => s.tab === "tmdb").map((s) => s.key),
    ["TMDB_API_KEY", "TMDB_WATCH_REGION", "PROVIDE_TMDB_KEY_TO_CLIENTS"],
  );
});
