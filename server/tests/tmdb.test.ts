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

// A show as TMDB answers it, with the seasons appended that exist, and the
// seasons each request asked for.
async function withShow<T>(
  seasonNumbers: number[],
  extra: object,
  run: (asked: number[][]) => Promise<T>,
): Promise<T> {
  const realFetch = globalThis.fetch;
  const previousKey = process.env.TMDB_API_KEY;
  process.env.TMDB_API_KEY = "test-key";
  const asked: number[][] = [];
  globalThis.fetch = (async (input: string | URL | Request) => {
    const { pathname, searchParams } = new URL(String(input));
    assert.equal(pathname, "/3/tv/7");
    const appended = searchParams.get("append_to_response")!.split(",");
    if (appended.length > 20) return new Response("{}", { status: 400 });
    const seasons = appended
      .filter((name) => name.startsWith("season/"))
      .map((name) => Number(name.split("/")[1]));
    asked.push(seasons);
    return Response.json({
      id: 7,
      name: "Example",
      seasons: seasonNumbers.map((season_number) => ({ season_number, episode_count: 1 })),
      ...extra,
      ...(appended.includes("watch/providers")
        ? {
            "watch/providers": { results: { US: { flatrate: [{ provider_name: "Netflix" }] } } },
          }
        : {}),
      ...Object.fromEntries(
        seasons
          .filter((season) => seasonNumbers.includes(season))
          .map((season) => [
            `season/${season}`,
            {
              episodes: [
                { id: 4567, episode_number: 1, name: "One", air_date: "2024-01-01", crew: [1] },
              ],
            },
          ]),
      ),
    });
  }) as typeof fetch;
  try {
    return await run(asked);
  } finally {
    globalThis.fetch = realFetch;
    if (previousKey === undefined) delete process.env.TMDB_API_KEY;
    else process.env.TMDB_API_KEY = previousKey;
  }
}

const datedSeasons = (details: any) =>
  details.seasons.filter((s: any) => s.episodes).map((s: any) => s.season_number);

test("a show with stored details takes one request, its seasons picked from them", () =>
  withShow([0, 1, 2, 3, 4, 5], { last_episode_to_air: { season_number: 5 } }, async (asked) => {
    const stored = {
      last_episode_to_air: { season_number: 5 },
      seasons: [0, 1, 2, 3, 4, 5].map((season_number) => ({ season_number })),
    };
    const details = await fetchShowDetailsWithProviders(7, "US", [1], stored);
    // The viewer's season and the next, the latest, the specials, and one that
    // may have been announced since.
    assert.deepEqual(asked, [[1, 2, 5, 0, 6]]);
    assert.deepEqual(datedSeasons(details), [0, 1, 2, 5]);
    assert.deepEqual(details.seasons[1].episodes, [
      { id: 4567, episode_number: 1, name: "One", air_date: "2024-01-01" },
    ]);
    assert.deepEqual(details.watch_providers, { flatrate: [{ provider_name: "Netflix" }] });
    assert.equal(details.service, "Netflix");
    assert.deepEqual(
      Object.keys(details).filter((key) => key.includes("/")),
      [],
      "nothing appended is stored as it came",
    );
  }));

test("seasons the answer calls for that were not asked for take one more request", () =>
  withShow([0, 1, 2, 3], { last_episode_to_air: { season_number: 3 } }, async (asked) => {
    const details = await fetchShowDetailsWithProviders(7, "US", []);
    assert.deepEqual(asked, [[], [3, 0]]);
    assert.deepEqual(datedSeasons(details), [0, 3]);
  }));

test("more seasons than TMDB takes in one request are split", () => {
  const all = Array.from({ length: 50 }, (_, i) => i + 1);
  return withShow(all, {}, async (asked) => {
    const details = await fetchShowDetailsWithProviders(7, "US", all);
    assert.deepEqual(
      asked.map((seasons) => seasons.length),
      [19, 20, 11],
    );
    assert.deepEqual(datedSeasons(details), all);
  });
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
