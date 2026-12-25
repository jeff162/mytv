import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test, { after, beforeEach } from "node:test";

import fixture from "../../test/fixtures/release-check.json";
import { isNewerVersion, isReleaseCheckDue, readLatestRelease } from "../../src/lib/releaseCheck";

// clients/flutter/test/release_check_test.dart reads the same fixture.

process.env.DB_NAME = path.join(
  fs.mkdtempSync(path.join(os.tmpdir(), "mytv-release-check-")),
  "test.db",
);
const { db } = await import("../db");
const { checkForReleaseIfDue } = await import("../releaseCheck");
const routes = (await import("../routes/releaseCheck")).default;

const DAY = 24 * 60 * 60 * 1000;

for (const { candidate, running, newer } of fixture.newer) {
  test(`${candidate} is ${newer ? "" : "not "}newer than "${running}"`, () => {
    assert.equal(isNewerVersion(candidate, running), newer);
  });
}
for (const { name, answer, version } of fixture.releases) {
  test(`the release in GitHub's answer: ${name}`, () => {
    assert.equal(readLatestRelease(answer), version);
  });
}
for (const { name, checkedDaysAgo, attemptedDaysAgo, due } of fixture.due) {
  test(`whether a check is due: ${name}`, () => {
    const now = Date.UTC(2026, 11, 1);
    const at = (days: number | null) => (days === null ? null : now - days * DAY);
    assert.equal(isReleaseCheckDue(at(checkedDaysAgo), at(attemptedDaysAgo), now), due);
  });
}

// GitHub, as the server sees it. Every other request goes through.
const realFetch = globalThis.fetch;
const asked: string[] = [];
let github: () => Response | Promise<Response>;
globalThis.fetch = async (input, init) => {
  const url = String(input);
  if (!url.startsWith("https://api.github.com/")) return realFetch(input, init);
  asked.push(url);
  return github();
};

const app = express();
app.use(express.json());
app.use(routes);
const server = app.listen(0);
const base = () => `http://localhost:${(server.address() as { port: number }).port}`;
const request = async (method: string, path: string, body?: unknown) => {
  const response = await realFetch(base() + path, {
    method,
    headers: { "Content-Type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return { code: response.status, body: await response.json() };
};
after(() => {
  globalThis.fetch = realFetch;
  server.close();
});

// Each test's checks happen long after the one before, so its last try never holds them back.
let now = Date.now();
beforeEach(() => {
  now += 1000 * DAY;
  asked.length = 0;
  github = () => Response.json({ tag_name: "v99.0.0" });
  db.exec(
    "UPDATE instance SET releaseCheckEnabled = 0, releaseCheckedAt = NULL, latestRelease = NULL",
  );
});

test("nothing is asked until the household turns the check on", async () => {
  assert.equal((await request("GET", "/api/release-check")).body.enabled, false);
  await checkForReleaseIfDue(now);
  assert.deepEqual(asked, []);

  assert.equal((await request("PUT", "/api/release-check", { enabled: true })).body.enabled, true);
  await checkForReleaseIfDue(now);
  assert.equal(asked.length, 1);
  assert.match(asked[0], /^https:\/\/api\.github\.com\/repos\/[^/]+\/[^/]+\/releases\/latest$/);
  const { body } = await request("GET", "/api/release-check");
  assert.equal(body.latestVersion, "99.0.0");
  assert.match(body.serverVersion, /^\d+\.\d+\.\d+$/);
  assert.equal(typeof body.checkedAt, "number");
});

test("Check Now works with the automatic check off, and leaves it off", async () => {
  const { body } = await request("POST", "/api/release-check/now");
  assert.equal(body.latestVersion, "99.0.0");
  assert.equal(body.checkFailed, false);
  assert.equal(body.enabled, false);
});

test("a failed check says so and keeps what the last one found", async () => {
  const before = (await request("POST", "/api/release-check/now")).body;
  for (const failure of [
    () => Response.json({ message: "Not Found" }, { status: 404 }),
    () => new Response("<html>"),
    () => Promise.reject(new TypeError("fetch failed")),
  ]) {
    github = failure;
    const { code, body } = await request("POST", "/api/release-check/now");
    assert.equal(code, 200);
    assert.equal(body.checkFailed, true);
    assert.equal(body.latestVersion, before.latestVersion);
    assert.equal(body.checkedAt, before.checkedAt);
  }
});

test("the setting takes only true or false", async () => {
  assert.equal((await request("PUT", "/api/release-check", { enabled: "yes" })).code, 400);
  assert.equal((await request("GET", "/api/release-check")).body.enabled, false);
});
