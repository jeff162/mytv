import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import {
  effectivePageFilter,
  filterRecommendations,
  filterShows,
  isPageFilterOn,
  parsePageFilter,
  recommenderChoices,
  type FilterPage,
  type PageFilter,
} from "../../src/lib/pageFilter";
import type { RecommenderParentKind } from "../../src/lib/recommenders";
import type { MediaType } from "../../src/lib/titleIdentity";

type Fixture = {
  recommenders: Array<{
    parentKind: RecommenderParentKind;
    parentId: string;
    contactId: string | null;
    name: string;
    createdAt: number;
  }>;
  shows: Array<{
    id: string;
    rating: number | null;
    suggestToOthers: 0 | 1;
    mediaType?: MediaType;
  }>;
  recommendations: Array<{ id: string; mediaType?: MediaType }>;
  choices: Array<{ key: string; name: string; isFriend: boolean }>;
  cases: Array<{
    id: string;
    page: FilterPage;
    // Without mediaType, both.
    filter: Omit<PageFilter, "mediaType"> & { mediaType?: MediaType };
    on: boolean;
    expected: string[];
  }>;
};

const fixture = JSON.parse(
  readFileSync(new URL("../../test/fixtures/page-filter.json", import.meta.url), "utf8"),
) as Fixture;

test("page filter fixture: recommender choices", () => {
  assert.deepEqual(recommenderChoices(fixture.recommenders), fixture.choices);
});

for (const fixtureCase of fixture.cases) {
  test(`page filter fixture: ${fixtureCase.id}`, () => {
    const { page } = fixtureCase;
    const filter: PageFilter = {
      ...fixtureCase.filter,
      mediaType: fixtureCase.filter.mediaType ?? null,
    };
    const rows = fixture.recommenders;
    const kept =
      page === "recs"
        ? filterRecommendations(fixture.recommendations, rows, filter)
        : filterShows(fixture.shows, rows, filter, page);
    assert.deepEqual(
      kept.map((item) => item.id),
      fixtureCase.expected,
    );
    assert.equal(isPageFilterOn(effectivePageFilter(filter, page, rows)), fixtureCase.on);
  });
}

test("a stored filter keeps only what is well formed", () => {
  assert.deepEqual(
    parsePageFilter(
      JSON.stringify({
        recommendedBy: ["name:jo", 3],
        ratings: ["ok", "great"],
        suggestToOthers: 1,
      }),
    ),
    { recommendedBy: ["name:jo"], ratings: ["ok"], suggestToOthers: false, mediaType: null },
  );
  assert.equal(parsePageFilter(JSON.stringify({ mediaType: "movie" })).mediaType, "movie");
  assert.equal(parsePageFilter(JSON.stringify({ mediaType: "anime" })).mediaType, null);
  assert.deepEqual(parsePageFilter("not json"), {
    recommendedBy: [],
    ratings: [],
    suggestToOthers: false,
    mediaType: null,
  });
});
