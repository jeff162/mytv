import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import {
  fetchShowDetailsWithProviders,
  movieDetailsAsStored,
  readSearchSuggestions,
  type TmdbSearchSuggestion,
} from "../services/tmdb";

function readFixture<T>(name: string): T {
  return JSON.parse(
    readFileSync(new URL(`../../test/fixtures/${name}`, import.meta.url), "utf8"),
  ) as T;
}

const searchFixture = readFixture<{
  cases: Array<{ id: string; response: unknown; expected: TmdbSearchSuggestion[] }>;
}>("tmdb-search.json");

for (const fixtureCase of searchFixture.cases) {
  test(`tmdb search fixture: ${fixtureCase.id}`, () => {
    assert.deepEqual(readSearchSuggestions(fixtureCase.response), fixtureCase.expected);
  });
}

const movieFixture = readFixture<{
  cases: Array<{ id: string; region: string; response: unknown; expected: unknown }>;
}>("tmdb-movie-details.json");

for (const fixtureCase of movieFixture.cases) {
  test(`tmdb movie details fixture: ${fixtureCase.id}`, () => {
    assert.deepEqual(
      movieDetailsAsStored(fixtureCase.response, fixtureCase.region),
      fixtureCase.expected,
    );
  });
}

test("a show's details with providers take one request, plus each season once", async () => {
  const realFetch = globalThis.fetch;
  const previousKey = process.env.TMDB_API_KEY;
  process.env.TMDB_API_KEY = "test-key";
  const seasonRequests: string[] = [];
  const otherRequests: string[] = [];
  globalThis.fetch = (async (input: string | URL | Request) => {
    const { pathname } = new URL(String(input instanceof Request ? input.url : input));
    if (pathname.includes("/season/")) {
      seasonRequests.push(pathname);
      return Response.json({
        episodes: [{ id: 4567, episode_number: 1, name: "One", air_date: "2024-01-01" }],
      });
    }
    otherRequests.push(pathname);
    return Response.json({
      "watch/providers": { results: { US: { flatrate: [{ provider_name: "Netflix" }] } } },
      id: 7,
      name: "Example",
      last_episode_to_air: { season_number: 2 },
      seasons: [{ season_number: 1 }, { season_number: 2 }],
    });
  }) as typeof fetch;
  try {
    const details = await fetchShowDetailsWithProviders(7, "US", [1]);
    assert.equal(details.seasons[1].episodes[0].air_date, "2024-01-01");
    assert.equal(details.seasons[1].episodes[0].id, 4567, "kept for episode marks");
    assert.deepEqual(seasonRequests.sort(), ["/3/tv/7/season/1", "/3/tv/7/season/2"]);
    assert.deepEqual(otherRequests, ["/3/tv/7"]);
    assert.deepEqual(details.watch_providers, { flatrate: [{ provider_name: "Netflix" }] });
    assert.equal(details.service, "Netflix");
    assert.equal("watch/providers" in details, false, "stored once, for the region");
  } finally {
    globalThis.fetch = realFetch;
    if (previousKey === undefined) delete process.env.TMDB_API_KEY;
    else process.env.TMDB_API_KEY = previousKey;
  }
});

test("season 0's dates are fetched too, without taking a regular season's place", async () => {
  const realFetch = globalThis.fetch;
  const previousKey = process.env.TMDB_API_KEY;
  process.env.TMDB_API_KEY = "test-key";
  const seasonRequests: string[] = [];
  globalThis.fetch = (async (input: string | URL | Request) => {
    const { pathname } = new URL(String(input instanceof Request ? input.url : input));
    if (pathname.includes("/season/")) {
      seasonRequests.push(pathname);
      return Response.json({ episodes: [{ id: 1, episode_number: 1, air_date: "2024-01-01" }] });
    }
    return Response.json({
      id: 7,
      last_episode_to_air: { season_number: 5 },
      next_episode_to_air: { season_number: 6 },
      seasons: [0, 1, 2, 3, 4, 5, 6].map((season_number) => ({ season_number })),
    });
  }) as typeof fetch;
  try {
    const details = await fetchShowDetailsWithProviders(7, "US", [1]);
    assert.deepEqual(
      seasonRequests.sort(),
      [0, 1, 2, 5, 6].map((n) => `/3/tv/7/season/${n}`),
    );
    assert.equal(details.seasons[0].episodes[0].air_date, "2024-01-01");
  } finally {
    globalThis.fetch = realFetch;
    if (previousKey === undefined) delete process.env.TMDB_API_KEY;
    else process.env.TMDB_API_KEY = previousKey;
  }
});

test("a failed TMDB request is logged without the key", async () => {
  const realFetch = globalThis.fetch;
  const realError = console.error;
  const previousKey = process.env.TMDB_API_KEY;
  process.env.TMDB_API_KEY = "secret-test-key";
  const logged: string[] = [];
  globalThis.fetch = (async () => {
    throw new TypeError("fetch failed");
  }) as typeof fetch;
  console.error = (...args: unknown[]) => logged.push(args.map(String).join(" "));
  try {
    assert.equal(await fetchShowDetailsWithProviders(7), null);
    assert.ok(logged.length > 0, "the failure was logged");
    for (const line of logged) assert.ok(!line.includes("secret-test-key"), line);
  } finally {
    globalThis.fetch = realFetch;
    console.error = realError;
    if (previousKey === undefined) delete process.env.TMDB_API_KEY;
    else process.env.TMDB_API_KEY = previousKey;
  }
});
