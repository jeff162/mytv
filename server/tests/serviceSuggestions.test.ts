import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import {
  elsewhereAvailability,
  recommendationServices,
  suggestServices,
  type ElsewhereAvailability,
} from "../../src/lib/sourceGraph";
import type { MediaType } from "../../src/lib/titleIdentity";
import type { Source, TmdbShowData } from "../../src/lib/types";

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
  cases: Array<{
    id: string;
    sources: FixtureSource[];
    tmdbData: TmdbShowData | null;
    expected: { matches: string[]; hint: string | null };
  }>;
};

const fixture = JSON.parse(
  readFileSync(new URL("../../test/fixtures/service-suggestions.json", import.meta.url), "utf8"),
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
  test(`service suggestions fixture: ${fixtureCase.id}`, () => {
    assert.deepEqual(
      suggestServices(fixtureCase.tmdbData, fixtureCase.sources.map(asSource)),
      fixtureCase.expected,
    );
  });
}

type RecommendationFixture = {
  cases: Array<{
    id: string;
    sources: FixtureSource[];
    recommendation: { mediaType: MediaType; service: string | null };
    tmdbData: TmdbShowData | null;
    expected: string[];
  }>;
  elsewhere: {
    cases: Array<{
      id: string;
      tmdbData: TmdbShowData | null;
      expected: ElsewhereAvailability | null;
    }>;
  };
};

const recommendationFixture = JSON.parse(
  readFileSync(
    new URL("../../test/fixtures/recommendation-services.json", import.meta.url),
    "utf8",
  ),
) as RecommendationFixture;

for (const fixtureCase of recommendationFixture.cases) {
  test(`recommendation services fixture: ${fixtureCase.id}`, () => {
    assert.deepEqual(
      recommendationServices(
        fixtureCase.recommendation,
        fixtureCase.tmdbData,
        fixtureCase.sources.map(asSource),
      ),
      fixtureCase.expected,
    );
  });
}

for (const fixtureCase of recommendationFixture.elsewhere.cases) {
  test(`recommendation elsewhere fixture: ${fixtureCase.id}`, () => {
    assert.deepEqual(elsewhereAvailability(fixtureCase.tmdbData), fixtureCase.expected);
  });
}
