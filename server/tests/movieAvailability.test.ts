import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import {
  availableSinceAfterRefresh,
  movieAvailability,
  watchedOnSuggestions,
  watchNowMovieSections,
} from "../../src/lib/movieAvailability";
import type { Show, Source, TmdbShowData } from "../../src/lib/types";

type FixtureSource = {
  id: string;
  name: string;
  type?: "streaming" | "ota";
  networkName?: string;
  aliasForSourceId?: string;
  providedBySourceId?: string;
  isActive?: boolean;
  suspendedAt?: number;
};

type Fixture = {
  today: string;
  cases: Array<{
    id: string;
    sources: FixtureSource[];
    tmdbData: TmdbShowData | null;
    expected: ReturnType<typeof movieAvailability>;
  }>;
  availableSince: {
    now: number;
    sources: FixtureSource[];
    cases: Array<{
      id: string;
      previous: TmdbShowData | null;
      next: TmdbShowData | null;
      availableSince: number | null;
      expected: number | null;
    }>;
  };
  sections: {
    sources: FixtureSource[];
    shows: Array<{
      id: string;
      title: string;
      mediaType: "tv" | "movie";
      isArchived?: boolean;
      createdAt: number;
      tmdbData: TmdbShowData | null;
    }>;
    expected: { available: string[]; elsewhere: string[]; coming: string[] };
  };
  watchedOn: {
    cases: Array<{
      id: string;
      sources: FixtureSource[];
      tmdbData: TmdbShowData | null;
      expected: ReturnType<typeof watchedOnSuggestions>;
    }>;
  };
};

const fixture = JSON.parse(
  readFileSync(new URL("../../test/fixtures/movie-availability.json", import.meta.url), "utf8"),
) as Fixture;

function asSource(input: FixtureSource): Source {
  return {
    id: input.id,
    name: input.name,
    type: input.type ?? "streaming",
    isActive: input.isActive === false ? 0 : 1,
    networkName: input.networkName ?? null,
    aliasForSourceId: input.aliasForSourceId ?? null,
    providedBySourceId: input.providedBySourceId ?? null,
    suspendedAt: input.suspendedAt ?? null,
  };
}

for (const fixtureCase of fixture.cases) {
  test(`movie availability fixture: ${fixtureCase.id}`, () => {
    assert.deepEqual(
      movieAvailability(fixtureCase.tmdbData, fixtureCase.sources.map(asSource), fixture.today),
      fixtureCase.expected,
    );
  });
}

for (const sinceCase of fixture.availableSince.cases) {
  test(`movie availableSince fixture: ${sinceCase.id}`, () => {
    assert.equal(
      availableSinceAfterRefresh({
        previousTmdbData: sinceCase.previous,
        nextTmdbData: sinceCase.next,
        availableSince: sinceCase.availableSince,
        sources: fixture.availableSince.sources.map(asSource),
        now: fixture.availableSince.now,
        today: fixture.today,
      }),
      sinceCase.expected,
    );
  });
}

test("movie sections fixture: membership and order", () => {
  const shows = fixture.sections.shows.map(
    (input) =>
      ({
        id: input.id,
        title: input.title,
        mediaType: input.mediaType,
        isArchived: input.isArchived ? 1 : 0,
        createdAt: input.createdAt,
        tmdbData: input.tmdbData,
      }) as Show,
  );
  const sections = watchNowMovieSections(
    shows,
    fixture.sections.sources.map(asSource),
    fixture.today,
  );
  const ids = (listings: Array<{ movie: Show }>) => listings.map((l) => l.movie.id);
  assert.deepEqual(
    {
      available: ids(sections.available),
      elsewhere: ids(sections.elsewhere),
      coming: ids(sections.coming),
    },
    fixture.sections.expected,
  );
});

for (const fixtureCase of fixture.watchedOn.cases) {
  test(`watched on fixture: ${fixtureCase.id}`, () => {
    assert.deepEqual(
      watchedOnSuggestions(fixtureCase.tmdbData, fixtureCase.sources.map(asSource)),
      fixtureCase.expected,
    );
  });
}
