import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

// Which titles a refresh asks TMDB about, and what it does when TMDB fails
// (server/services/titleRefresh.ts).

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-title-refresh-"));
process.env.DB_NAME = path.join(tempDir, "test.db");
process.env.TMDB_API_KEY = "test-key";
process.env.TMDB_WATCH_REGION = "US";

const { db } = await import("../db");
const { insertRecommendation, insertShow } = await import("../rowInserts");
const { refreshTitles, RETRY_AFTER_FAILURE_MS } = await import("../services/titleRefresh");
const { TmdbFailure } = await import("../services/tmdb");

const HOUR = 60 * 60 * 1000;
const realFetch = globalThis.fetch;

// The TMDB paths asked for, the seasons appended to them, and what TMDB
// answers to each path: a status, or a title found with those seasons.
let asked: string[] = [];
let askedSeasons: number[] = [];
let retryAfter: string | null = null;
let answer: (path: string) => number | "offline";
let beforeAnswer: () => Promise<void> | void;

globalThis.fetch = (async (input: string | URL | Request) => {
  const { pathname, searchParams } = new URL(String(input));
  const tmdbPath = pathname.replace("/3/", "/");
  asked.push(tmdbPath);
  await beforeAnswer();
  const status = answer(tmdbPath);
  if (status === "offline") throw new TypeError("fetch failed");
  if (status !== 200) {
    return new Response("{}", {
      status,
      headers: retryAfter === null ? {} : { "retry-after": retryAfter },
    });
  }
  const seasons = [
    ...(searchParams.get("append_to_response") ?? "").matchAll(/season\/(\d+)/g),
  ].map((match) => Number(match[1]));
  askedSeasons.push(...seasons);
  const id = Number(tmdbPath.split("/")[2]);
  return Response.json({
    id,
    name: `Title ${id}`,
    title: `Title ${id}`,
    ...Object.fromEntries(
      seasons.map((n) => [`season/${n}`, { episodes: [{ episode_number: 1 }] }]),
    ),
    ...(tmdbPath.startsWith("/tv/")
      ? { seasons: [1, 2, 3, 4, 5, 6].map((n) => ({ season_number: n, episode_count: 1 })) }
      : {}),
  });
}) as typeof fetch;

test.after(() => {
  globalThis.fetch = realFetch;
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec("DELETE FROM shows; DELETE FROM recommendations;");
  asked = [];
  askedSeasons = [];
  retryAfter = null;
  answer = () => 200;
  beforeAnswer = () => {};
});

let rows = 0;
function addTitle(
  tmdbId: number,
  {
    ageHours,
    profileId = "a",
    mediaType = "movie" as "tv" | "movie",
    season = 1,
  }: {
    ageHours?: number;
    profileId?: string;
    mediaType?: "tv" | "movie";
    season?: number;
  } = {},
) {
  insertShow({
    id: `s${++rows}`,
    profileId,
    title: "Typed",
    mediaType,
    tmdbId,
    currentSeason: season,
  });
  if (ageHours !== undefined) {
    db.prepare(
      "UPDATE titles SET tmdbData = ?, watchRegion = 'US', fetchedAt = ? WHERE tmdbId = ?",
    ).run(JSON.stringify({ id: tmdbId }), Date.now() - ageHours * HOUR, tmdbId);
  }
}

const asks = () => asked.splice(0).sort();

test("opening the app fetches what is out of date, and Refresh all but what was just fetched", async () => {
  addTitle(1, { ageHours: 21 });
  addTitle(2, { ageHours: 19 });
  addTitle(3, { ageHours: 0.01 });
  addTitle(4);
  addTitle(5, { profileId: "b" });
  insertRecommendation({ id: "r", profileId: "a", title: "T", mediaType: "movie", tmdbId: 6 });

  assert.equal(await refreshTitles("a"), 3);
  assert.deepEqual(asks(), ["/movie/1", "/movie/4", "/movie/6"]);

  assert.equal(await refreshTitles("a"), 0);
  assert.equal(await refreshTitles("a", { all: true }), 1);
  assert.deepEqual(asks(), ["/movie/2"]);
});

test("a show gets the episodes of the season each profile is on, and the next", async () => {
  addTitle(1, { mediaType: "tv", season: 1 });
  addTitle(1, { mediaType: "tv", season: 4, profileId: "b" });
  await refreshTitles("a");
  assert.deepEqual(asks(), ["/tv/1"]);
  for (const season of [1, 2, 4, 5]) assert.ok(askedSeasons.includes(season), `${season}`);

  // A profile that has moved on to a season without them has it fetched again,
  // though the details are not old.
  db.prepare("UPDATE titles SET fetchedAt = ?").run(Date.now() - HOUR);
  assert.equal(await refreshTitles("a"), 0);
  db.exec("UPDATE titles SET tmdbData = json_remove(tmdbData, '$.seasons[1].episodes')");
  assert.equal(await refreshTitles("a"), 1);
});

test("a title only recommended is fetched without its episodes", async () => {
  insertRecommendation({ id: "r", profileId: "a", title: "T", mediaType: "tv", tmdbId: 7 });
  await refreshTitles("a");
  assert.deepEqual(asks(), ["/tv/7"]);
  db.prepare("UPDATE titles SET fetchedAt = ?").run(Date.now() - HOUR);
  assert.equal(await refreshTitles("a"), 0);
});

test("refreshes at the same time fetch a title once", async () => {
  addTitle(1);
  addTitle(1, { profileId: "b" });
  const counts = await Promise.all([
    refreshTitles("a"),
    refreshTitles("b"),
    refreshTitles("a", { all: true }),
  ]);
  assert.deepEqual(counts, [1, 0, 0]);
  assert.deepEqual(asks(), ["/movie/1"]);
});

test("a title deleted while the refresh runs is not asked about", async () => {
  addTitle(1);
  addTitle(2);
  beforeAnswer = () => {
    db.exec("DELETE FROM shows WHERE tmdbId = 2");
  };
  assert.equal(await refreshTitles("a"), 1);
  assert.deepEqual(asks(), ["/movie/1"]);
});

test("a title TMDB does not know is skipped", async () => {
  addTitle(1);
  addTitle(2);
  answer = (path) => (path === "/movie/1" ? 404 : 200);
  assert.equal(await refreshTitles("a"), 1);
});

for (const failure of [401, 429, 500, "offline"] as const) {
  test(`a refresh stops at the first title when TMDB answers ${failure}, and waits before the next`, async (t) => {
    let now = performance.now();
    t.mock.method(performance, "now", () => now);
    addTitle(1);
    addTitle(2);
    addTitle(3, { ageHours: 1 });
    answer = (path) => (path === "/movie/2" ? failure : 200);
    await assert.rejects(refreshTitles("a"), TmdbFailure);
    assert.deepEqual(asks(), ["/movie/1", "/movie/2"]);

    // Title 1 was stored, and title 2 waits.
    answer = () => 200;
    await assert.rejects(refreshTitles("a"), TmdbFailure);
    assert.deepEqual(asks(), []);
    now += RETRY_AFTER_FAILURE_MS;
    assert.equal(await refreshTitles("a"), 1);
    assert.deepEqual(asks(), ["/movie/2"]);
  });
}

test("Settings' Refresh does not wait after a failure, and its success ends the wait", async () => {
  addTitle(1);
  answer = () => 500;
  await assert.rejects(refreshTitles("a"), TmdbFailure);
  answer = () => 200;
  assert.equal(await refreshTitles("a", { all: true }), 1);
  addTitle(2);
  assert.equal(await refreshTitles("a"), 1);
});

test("a short rate limit is waited out once, and a long one stops the refresh for as long", async (t) => {
  let now = performance.now();
  t.mock.method(performance, "now", () => now);
  addTitle(1);
  retryAfter = "0";
  let refusals = 1;
  answer = () => (refusals-- > 0 ? 429 : 200);
  assert.equal(await refreshTitles("a"), 1);
  assert.deepEqual(asks(), ["/movie/1", "/movie/1"]);

  addTitle(2);
  refusals = 2;
  await assert.rejects(refreshTitles("a"), TmdbFailure);
  assert.deepEqual(asks(), ["/movie/2", "/movie/2"]);

  now += RETRY_AFTER_FAILURE_MS;
  refusals = 1;
  retryAfter = String((2 * RETRY_AFTER_FAILURE_MS) / 1000);
  await assert.rejects(refreshTitles("a"), TmdbFailure);
  assert.deepEqual(asks(), ["/movie/2"]);
  now += RETRY_AFTER_FAILURE_MS;
  await assert.rejects(refreshTitles("a"), TmdbFailure);
  assert.deepEqual(asks(), []);
  now += RETRY_AFTER_FAILURE_MS;
  assert.equal(await refreshTitles("a"), 1);
});

test("a title refreshed weekly waits for a week, as the profile that opens the app uses it", async () => {
  addTitle(1, { ageHours: 48, mediaType: "tv" });
  addTitle(1, { mediaType: "tv", profileId: "b" });
  db.exec("UPDATE shows SET isArchived = 1, status = 'archived' WHERE profileId = 'a'");
  assert.equal(await refreshTitles("a"), 0);
  assert.equal(await refreshTitles("a", { all: true }), 1, "Refresh covers it");

  const age = (hours: number) =>
    db.prepare("UPDATE titles SET fetchedAt = ?").run(Date.now() - hours * HOUR);
  age(48);
  assert.equal(await refreshTitles("a"), 0);
  assert.equal(await refreshTitles("b"), 1, "another profile still follows it");
  age(7 * 24);
  assert.equal(await refreshTitles("a"), 1);

  db.exec(
    "UPDATE shows SET isArchived = 0, status = 'watching'; UPDATE titles SET tmdbData = json_set(tmdbData, '$.status', 'Ended')",
  );
  age(48);
  assert.equal(await refreshTitles("a"), 0, "an ended show");
});
