import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import {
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
