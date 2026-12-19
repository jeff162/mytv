import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

// What every profile shares about a title (server/titles.ts).

const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-titles-"));
process.env.DB_NAME = path.join(tempDir, "test.db");

const { db } = await import("../db");
const { insertRecommendation, insertShow, insertSource } = await import("../rowInserts");
const { storeFetchedDetails } = await import("../services/fetchedTitles");
const { RECOMMENDATION_SELECT, SHOW_SELECT } = await import("../titles");

const TV = 100;
const MOVIE = 200;

test.after(() => {
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
});

test.beforeEach(() => {
  db.exec(
    "DELETE FROM shows; DELETE FROM recommendations; DELETE FROM sources; DELETE FROM sync_field_edits;",
  );
  assert.deepEqual(titles(), [], "titles go with the rows that use them");
});

const titles = () => db.prepare("SELECT mediaType, tmdbId FROM titles ORDER BY tmdbId").all();
const readShow = (id: string) => {
  const row = db.prepare(`${SHOW_SELECT} WHERE shows.id = ?`).get(id) as any;
  return { ...row, tmdbData: JSON.parse(row.tmdbData ?? "null") };
};
const season = (number: number, episodes?: string[]) => ({
  season_number: number,
  ...(episodes ? { episodes: episodes.map((name) => ({ name })) } : {}),
});
const details = (name: string, ...seasons: unknown[]) => ({ id: TV, name, seasons });

function addShow(id: string, profileId: string, tmdbData?: unknown) {
  insertShow({
    id,
    profileId,
    title: "Typed",
    mediaType: "tv",
    tmdbId: TV,
    updatedAt: 1000,
    tmdbData: tmdbData ? JSON.stringify(tmdbData) : null,
  });
}

test("details fetched for one profile reach every row of the title, and are no edit of it", () => {
  addShow("a1", "a");
  addShow("b1", "b");
  insertRecommendation({ id: "r1", profileId: "c", title: "Typed", mediaType: "tv", tmdbId: TV });

  storeFetchedDetails("tv", TV, { ...details("From TMDB"), poster_path: "/p.jpg" });

  const rec = db.prepare(`${RECOMMENDATION_SELECT} WHERE recommendations.id = 'r1'`).get() as any;
  for (const row of [readShow("a1"), readShow("b1"), rec]) {
    assert.equal(row.title, "From TMDB");
    assert.match(row.posterUrl, /p\.jpg$/);
  }
  assert.equal(readShow("b1").updatedAt, 1000);
  assert.deepEqual(titles(), [{ mediaType: "tv", tmdbId: TV }]);
});

test("a fetch keeps the episodes of seasons it does not carry", () => {
  addShow("a1", "a", details("Show", season(1, ["old"]), season(2, ["old"])));

  storeFetchedDetails("tv", TV, details("Show", season(1), season(2, ["new"]), season(3)));

  assert.deepEqual(readShow("a1").tmdbData.seasons, [
    season(1, ["old"]),
    season(2, ["new"]),
    season(3),
  ]);
});

test("details that come with a show fill in what the title lacks and replace nothing", () => {
  addShow("a1", "a", details("Stored", season(1), season(2, ["stored"])));
  addShow("b1", "b", details("Sent", season(1, ["sent"]), season(2, ["sent"])));

  assert.deepEqual(
    readShow("a1").tmdbData,
    details("Stored", season(1, ["sent"]), season(2, ["stored"])),
  );
});

test("another title's details are not stored", () => {
  addShow("a1", "a", { id: TV + 1, name: "Wrong" });
  assert.equal(readShow("a1").title, "Typed");
  assert.equal(readShow("a1").tmdbData, null);
});

test("a title goes with its last row, and an answer that comes after does not bring it back", () => {
  addShow("a1", "a");
  insertRecommendation({ id: "r1", profileId: "b", title: "Typed", mediaType: "tv", tmdbId: TV });
  db.prepare("DELETE FROM shows WHERE id = 'a1'").run();
  assert.equal(titles().length, 1);

  db.prepare("UPDATE recommendations SET tmdbId = 101 WHERE id = 'r1'").run();
  storeFetchedDetails("tv", TV, details("Late"));
  assert.deepEqual(titles(), []);
});

test("a movie becomes newly available only for the profiles with a source it is on", () => {
  const streaming = (provider: string) => ({
    id: MOVIE,
    title: "Film",
    watch_providers: { flatrate: [{ provider_name: provider }] },
  });
  for (const [profileId, source] of [
    ["a", "Netflix"],
    ["b", "Hulu"],
  ]) {
    insertSource({ id: `src-${profileId}`, profileId, name: source, type: "streaming" });
    insertShow({
      id: profileId,
      profileId,
      title: "Film",
      mediaType: "movie",
      tmdbId: MOVIE,
      tmdbData: JSON.stringify(streaming("Max")),
    });
  }

  storeFetchedDetails("movie", MOVIE, streaming("Netflix"));
  assert.ok(readShow("a").availableSince);
  assert.equal(readShow("b").availableSince, null);
});
