import assert from "node:assert/strict";
import express from "express";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

// Titles between the server and a device (server/services/titleSync.ts).

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-title-sync-"));
process.env.DB_NAME = path.join(tempDir, "test.db");
process.env.TMDB_API_KEY = "test-key";
process.env.TMDB_WATCH_REGION = "US";

const { db } = await import("../db");
const { insertRecommendation, insertShow, insertSource } = await import("../rowInserts");
const { storeFetchedDetails } = await import("../services/fetchedTitles");
const { exchangeTitles } = await import("../services/titleSync");
const syncRoutes = (await import("../routes/sync")).default;
const showsRoutes = (await import("../routes/shows")).default;

const app = express();
app.use(express.json());
app.use(syncRoutes, showsRoutes);
const server = app.listen(0, "127.0.0.1");
await new Promise((resolve) => server.once("listening", resolve));
const baseUrl = `http://127.0.0.1:${(server.address() as import("node:net").AddressInfo).port}`;

test.after(async () => {
  await new Promise((resolve) => server.close(resolve));
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec(
    "DELETE FROM shows; DELETE FROM recommendations; DELETE FROM sources; DELETE FROM profiles; INSERT INTO profiles (id, name) VALUES ('a', 'Pat'), ('b', 'Jo');",
  );
});

const request = async (url: string, body?: unknown) => {
  const response = await fetch(`${baseUrl}${url}`, {
    headers: { "x-profile-id": "a", "content-type": "application/json" },
    ...(body ? { method: "POST", body: JSON.stringify(body) } : {}),
  });
  assert.equal(response.status, 200);
  return (await response.json()) as any;
};

const details = (id: number, name = "Show", extra = {}) => ({
  id,
  name,
  watch_region: "US",
  ...extra,
});
const addShow = (tmdbId: number, profileId = "a", extra = {}) =>
  insertShow({
    id: `${profileId}${tmdbId}`,
    profileId,
    title: "Typed",
    mediaType: "tv",
    tmdbId,
    ...extra,
  });
const sent = (tmdbId: number, extra = {}) => ({
  mediaType: "tv",
  tmdbId,
  fetchedAt: 5000,
  posterUrl: null,
  tmdbData: details(tmdbId, "Sent"),
  ...extra,
});
const stored = (tmdbId: number) => {
  const row = db.prepare("SELECT * FROM titles WHERE tmdbId = ?").get(tmdbId) as any;
  return row && { ...row, tmdbData: JSON.parse(row.tmdbData ?? "null") };
};

test("a profile's titles are listed with their ages, and no other profile's", async () => {
  addShow(1);
  addShow(2, "b");
  insertRecommendation({ id: "r", profileId: "a", title: "R", mediaType: "movie", tmdbId: 3 });
  storeFetchedDetails("tv", 1, details(1, "Show", { poster_path: "/p.jpg" }), 4000);

  const bare = { hasDetails: false, hasPoster: false, watchRegion: null, fetchedAt: null };
  assert.deepEqual(await request("/api/sync/titles"), {
    success: true,
    watchRegion: "US",
    asksTmdb: true,
    titles: [
      { ...bare, mediaType: "movie", tmdbId: 3 },
      {
        mediaType: "tv",
        tmdbId: 1,
        hasDetails: true,
        hasPoster: true,
        watchRegion: "US",
        fetchedAt: 4000,
      },
    ],
  });
});

test("the titles asked for are given, except those the profile does not have", async () => {
  addShow(1);
  addShow(2, "b");
  storeFetchedDetails("tv", 1, details(1), 4000);
  storeFetchedDetails("tv", 2, details(2), 4000);
  const { titles } = await request("/api/sync/titles", {
    want: [1, 2, 9].map((tmdbId) => ({ mediaType: "tv", tmdbId })),
  });
  assert.deepEqual(titles, [
    {
      mediaType: "tv",
      tmdbId: 1,
      fetchedAt: 4000,
      posterUrl: null,
      tmdbData: JSON.stringify(details(1)),
    },
  ]);
});

test("a newer title is taken for every profile, and an older one is not", () => {
  addShow(1);
  addShow(1, "b");
  storeFetchedDetails("tv", 1, details(1, "Here"), 4000);

  assert.deepEqual(exchangeTitles("a", [sent(1, { fetchedAt: 3999 })], []).stored, []);
  assert.equal(stored(1).title, "Here");

  const taken = exchangeTitles("a", [sent(1)], []).stored;
  assert.deepEqual(taken, [{ mediaType: "tv", tmdbId: 1, fetchedAt: 5000 }]);
  assert.equal(stored(1).title, "Sent");
  assert.equal(stored(1).fetchedAt, 5000);
});

test("a title fetched ahead of this clock is stored as fetched now", () => {
  addShow(1);
  const before = Date.now();
  const [taken] = exchangeTitles("a", [sent(1, { fetchedAt: before + 1e9 })], []).stored;
  assert.ok(taken.fetchedAt! >= before && taken.fetchedAt! <= Date.now());
  assert.equal(stored(1).fetchedAt, taken.fetchedAt);
});

test("a poster alone is taken for a title with nothing", () => {
  addShow(1);
  const posterUrl = "https://image.tmdb.org/t/p/w500/p.jpg";
  exchangeTitles("a", [sent(1, { fetchedAt: null, tmdbData: null, posterUrl })], []);
  assert.equal(stored(1).posterUrl, `/api/image-proxy?url=${encodeURIComponent(posterUrl)}`);
  assert.equal(stored(1).tmdbData, null);
});

test("what is not the title's details is refused, and the rest of the batch is taken", () => {
  const bad = {
    "another title's": { tmdbData: details(99) },
    "no name": { tmdbData: { id: 1 } },
    "a list": { tmdbData: [1] },
    "seasons of another shape": { tmdbData: details(1, "Bad", { seasons: [null] }) },
    "episodes of another shape": {
      tmdbData: details(1, "Bad", { seasons: [{ season_number: 1, episodes: "x" }] }),
    },
    "text for a time": { fetchedAt: "2025-01-01" },
    "an unknown media type": { mediaType: "book" },
    "no media type": { mediaType: undefined },
    "a fractional id": { tmdbId: 1.5 },
  };
  for (const [what, change] of Object.entries(bad)) {
    db.exec("DELETE FROM shows");
    addShow(1);
    addShow(2);
    const { stored: taken } = exchangeTitles("a", [null, sent(1, change), sent(2)], []);
    assert.deepEqual(
      taken.map((title) => title.tmdbId),
      [2],
      what,
    );
    assert.equal(stored(1)?.tmdbData ?? null, null, what);
  }
});

test("a title the profile does not have is not taken", () => {
  addShow(2, "b");
  assert.deepEqual(exchangeTitles("a", [sent(2), sent(3)], []).stored, []);
  assert.equal(stored(2)?.tmdbData ?? null, null);
  assert.equal(stored(3), undefined);
});

test("a movie a device saw arrive becomes available for the profiles with a source it is on", () => {
  const movie = (providers: object) => ({
    id: 5,
    title: "Film",
    watch_region: "US",
    watch_providers: providers,
  });
  for (const profileId of ["a", "b"]) {
    insertShow({ id: `${profileId}5`, profileId, title: "Film", mediaType: "movie", tmdbId: 5 });
  }
  insertSource({ id: "src", profileId: "b", name: "Netflix", type: "streaming" });
  storeFetchedDetails("movie", 5, movie({}), 4000);
  exchangeTitles(
    "a",
    [
      {
        mediaType: "movie",
        tmdbId: 5,
        fetchedAt: 5000,
        tmdbData: movie({ flatrate: [{ provider_name: "Netflix" }] }),
      },
    ],
    [],
  );
  const since = db.prepare("SELECT id, availableSince IS NOT NULL AS isNew FROM shows ORDER BY id");
  assert.deepEqual(since.all(), [
    { id: "a5", isNew: 0 },
    { id: "b5", isNew: 1 },
  ]);
});

test("a snapshot's rows carry no title details, and the web app's list does", async () => {
  addShow(1);
  insertRecommendation({ id: "r", profileId: "a", title: "R", mediaType: "tv", tmdbId: 1 });
  storeFetchedDetails("tv", 1, details(1, "Show", { poster_path: "/p.jpg" }), 4000);

  const snapshot = await request("/api/sync/snapshot");
  for (const row of [snapshot.shows[0], snapshot.recommendations[0]]) {
    assert.equal(row.title, "Show");
    for (const field of ["posterUrl", "tmdbData", "totalSeasons", "lastAiredDate"]) {
      assert.ok(!(field in row), field);
    }
  }
  const [show] = await request("/api/shows");
  assert.ok(show.tmdbData && show.posterUrl);
});
