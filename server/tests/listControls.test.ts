import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import {
  letterTargets,
  LETTER_STRIP_MIN_TITLES,
  matchesSearch,
  parseSort,
  sortTitles,
  titleLetter,
  type ListSort,
  type SortList,
} from "../../src/lib/listControls";
import type { Show, Source } from "../../src/lib/types";

const fixture = JSON.parse(
  readFileSync(new URL("../../test/fixtures/list-controls.json", import.meta.url), "utf8"),
) as {
  sources: Source[];
  shows: Show[];
  sorted: Record<string, string[]>;
  search: Array<{ search: string; expected: string[] }>;
  letters: Array<{ title: string; letter: string }>;
  stored: Array<{ list: SortList; stored: string | null; expected: ListSort }>;
};

for (const [sort, expected] of Object.entries(fixture.sorted)) {
  test(`list controls: sort by ${sort}`, () => {
    const sorted = sortTitles(fixture.shows, sort as ListSort, fixture.sources);
    assert.deepEqual(
      sorted.map((show) => show.id),
      expected,
    );
  });
}

test("list controls: search", () => {
  for (const { search, expected } of fixture.search) {
    const found = fixture.shows.filter((show) => matchesSearch(show.title, search));
    assert.deepEqual(
      found.map((show) => show.id),
      expected,
      search,
    );
  }
});

test("list controls: letters", () => {
  for (const { title, letter } of fixture.letters) assert.equal(titleLetter(title), letter, title);
});

test("list controls: a stored sort the list does not offer is its usual order", () => {
  for (const c of fixture.stored) assert.equal(parseSort(c.list, c.stored), c.expected);
});

test("list controls: the strip has each letter once, and only for a long list", () => {
  const titles = Array.from({ length: LETTER_STRIP_MIN_TITLES }, (_, i) => ({
    id: String(i),
    title: i < 5 ? "Alpha" : "Bravo",
  }));
  assert.deepEqual(letterTargets(titles), [
    { letter: "A", id: "0" },
    { letter: "B", id: "5" },
  ]);
  assert.deepEqual(letterTargets(titles.slice(1)), []);
});
