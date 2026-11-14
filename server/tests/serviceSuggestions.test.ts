import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import { suggestServices } from "../../src/lib/sourceGraph";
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
